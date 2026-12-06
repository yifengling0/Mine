// SPDX-License-Identifier: MIT
#include "cpu.hpp"
#include "../bridge/darwin_arm64_syscall.hpp"
#include "../bridge/sockets.hpp"
#include <thread>
#include <chrono>
#include "aes.hpp"
#include "../bridge/vm.hpp"
#include "../loader/common.hpp"
#include "../launcher/supervisor.hpp"
#include "../system/sync.hpp"
#include "../../sdk/include/mine/thread_abi.h"
#include <algorithm>
#include <atomic>
#include <bit>
#include <cerrno>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <cpuid.h>
#include <limits>
#include <optional>
#include <sys/random.h>
#include <sys/uio.h>
#include <unistd.h>
#include <utility>

namespace mine::arm64 {
namespace {
constexpr uint32_t negative = 1u << 31, zero = 1u << 30, carry = 1u << 29, overflow = 1u << 28;
constexpr uint64_t hostCallBase = 0xffff800000000000ull;
// Translated addresses use a 48-bit canonical range, including the upper
// half reserved for Mine's host-call tokens. Bit 55 selects the range.
constexpr uint64_t pointerAddressMask = 0x0000ffffffffffffull;
constexpr uint64_t pointerCodeMask = 0xff7f000000000000ull;
constexpr unsigned reservationGranule = 16;
constexpr size_t boundedHostCallBytes = 4096;
constexpr uint32_t pairCompareMask = 0xbfa07c00, pairCompareValue = 0x08207c00;

constexpr uint64_t unsignedPointer(uint64_t pointer) {
    return (pointer & pointerAddressMask) | ((pointer & (1ull << 55)) ? ~pointerAddressMask : 0);
}
constexpr uint64_t invalidPointer(uint64_t pointer, unsigned key) {
    return (pointer & ~(3ull << 61)) | (uint64_t(1 + (key & 1)) << 61);
}

// SipHash-2-4 over two little-endian 64-bit words, with the final length word.
// https://eprint.iacr.org/2012/351
constexpr uint64_t pointerCode(const std::array<uint64_t, 2> &key, uint64_t pointer, uint64_t modifier) {
    uint64_t a = key[0] ^ 0x736f6d6570736575ull, b = key[1] ^ 0x646f72616e646f6dull;
    uint64_t c = key[0] ^ 0x6c7967656e657261ull, d = key[1] ^ 0x7465646279746573ull;
    const auto round = [&] {
        a += b; b = std::rotl(b, 13) ^ a; a = std::rotl(a, 32);
        c += d; d = std::rotl(d, 16) ^ c;
        a += d; d = std::rotl(d, 21) ^ a;
        c += b; b = std::rotl(b, 17) ^ c; c = std::rotl(c, 32);
    };
    for (uint64_t word : {pointer, modifier, uint64_t{16} << 56}) {
        d ^= word;
        round(); round();
        a ^= word;
    }
    c ^= 255;
    round(); round(); round(); round();
    return a ^ b ^ c ^ d;
}
// Published SipHash test vector for bytes 00..0f with key bytes 00..0f.
static_assert(pointerCode({0x0706050403020100ull, 0x0f0e0d0c0b0a0908ull},
                          0x0706050403020100ull, 0x0f0e0d0c0b0a0908ull) == 0x3f2acc7f57c29bdbull);

constexpr bool pointerAuthHint(uint32_t word) {
    switch ((word >> 5) & 127) {
    case 7: case 8: case 10: case 12: case 14:
    case 24: case 25: case 26: case 27: case 28: case 29: case 30: case 31:
        return true;
    default:
        return false;
    }
}

uint64_t cachedRangeRemaining(const DataRanges::Cache &ranges, uint64_t address) {
    for (const auto &range : ranges)
        if (address >= range.start && address < range.end) return range.end - address;
    return 0;
}

struct alignas(16) AtomicPair { uint64_t low, high; };
void comparePair(void *address, uint64_t &low, uint64_t &high, uint64_t nextLow, uint64_t nextHigh) {
    static const bool available = [] {
        unsigned eax, ebx, ecx, edx;
        return __get_cpuid(1, &eax, &ebx, &ecx, &edx) && (ecx & bit_CMPXCHG16B);
    }();
    if (available) {
        asm volatile("lock cmpxchg16b %0" : "+m"(*static_cast<AtomicPair *>(address)), "+a"(low), "+d"(high)
                     : "b"(nextLow), "c"(nextHigh) : "cc", "memory");
    } else {
        // Atomic instructions run under the exclusive guest execution lock.
        auto *memory = static_cast<AtomicPair *>(address);
        if (memory->low == low && memory->high == high) *memory = {nextLow, nextHigh};
        else { low = memory->low; high = memory->high; }
    }
}

std::string hex(uint64_t value) {
    char buffer[19];
    std::snprintf(buffer, sizeof(buffer), "0x%llx", static_cast<unsigned long long>(value));
    return buffer;
}
constexpr uint64_t lowMask(unsigned bits) {
    return bits >= 64 ? UINT64_MAX : (uint64_t{1} << bits) - 1;
}
constexpr auto crcTable(uint32_t polynomial) {
    std::array<uint32_t, 256> table{};
    for (unsigned i = 0; i < table.size(); ++i) {
        uint32_t value = i;
        for (unsigned bit = 0; bit < 8; ++bit)
            value = (value >> 1) ^ ((value & 1) ? polynomial : 0);
        table[i] = value;
    }
    return table;
}
constexpr int64_t signedField(uint64_t value, unsigned bits) {
    auto sign = uint64_t{1} << (bits - 1);
    return std::bit_cast<int64_t>(((value & lowMask(bits)) ^ sign) - sign);
}
constexpr uint64_t rotateRight(uint64_t value, unsigned shift, unsigned bits) {
    shift %= bits;
    value &= lowMask(bits);
    if (!shift)
        return value;
    return (value >> shift) | ((value << (bits - shift)) & lowMask(bits));
}
uint64_t shifted(uint64_t value, unsigned kind, unsigned amount, unsigned bits) {
    value &= lowMask(bits);
    switch (kind) {
    case 0: return (value << amount) & lowMask(bits);
    case 1: return value >> amount;
    case 2: return uint64_t(signedField(value, bits) >> amount) & lowMask(bits);
    case 3: return rotateRight(value, amount, bits);
    }
    return 0;
}
uint64_t extend(uint64_t value, unsigned option) {
    unsigned bits = 8u << (option & 3);
    return option & 4 ? uint64_t(signedField(value, bits)) : value & lowMask(bits);
}
uint64_t reg(const State &state, unsigned index, bool stack = false) {
    return index < 31 ? state.x[index] : stack ? state.sp : 0;
}
void set(State &state, unsigned index, uint64_t value, unsigned bits, bool stack = false) {
    value &= lowMask(bits);
    if (index < 31)
        state.x[index] = value;
    else if (stack)
        state.sp = value;
}
uint32_t signZero(uint64_t value, unsigned bits) {
    value &= lowMask(bits);
    return (value >> (bits - 1) ? negative : 0) | (value ? 0 : zero);
}
uint64_t add(State &state, uint64_t left, uint64_t right, unsigned bits, bool subtract, bool flags) {
    uint64_t mask = lowMask(bits);
    left &= mask;
    right &= mask;
    uint64_t result = (subtract ? left - right : left + right) & mask;
    if (flags) {
        bool c = subtract ? left >= right : left > mask - right;
        uint64_t v = (left ^ result) & (subtract ? left ^ right : ~(left ^ right));
        state.nzcv = signZero(result, bits) | (c ? carry : 0) |
                     ((v >> (bits - 1)) & 1 ? overflow : 0);
    }
    return result;
}
uint64_t addCarry(State &state, uint64_t left, uint64_t right, unsigned bits, bool subtract, bool flags) {
    uint64_t mask = lowMask(bits);
    left &= mask;
    right = (subtract ? ~right : right) & mask;
    const bool c = state.nzcv & carry;
    uint64_t sum = (left + right) & mask;
    uint64_t result = (sum + c) & mask;
    if (flags) {
        uint64_t v = (left ^ result) & ~(left ^ right);
        state.nzcv = signZero(result, bits) | ((left > mask - right || (c && sum == mask)) ? carry : 0) |
                     ((v >> (bits - 1)) & 1 ? overflow : 0);
    }
    return result;
}
} // namespace
std::optional<BitMasks> decodeBitMasks(unsigned n, unsigned s, unsigned r, unsigned bits, bool logical) {
    unsigned length = std::bit_width((n << 6) | ((~s) & 63));
    if (length < 2)
        return {};
    unsigned element = 1u << (length - 1);
    unsigned levels = element - 1;
    if (element > bits || (logical && (s & levels) == levels))
        return {};
    s &= levels;
    r &= levels;
    uint64_t write = rotateRight(lowMask(s + 1), r, element);
    uint64_t test = lowMask(((s - r) & levels) + 1);
    BitMasks masks{0, 0};
    for (unsigned shift = 0; shift < bits; shift += element) {
        masks.write |= write << shift;
        masks.test |= test << shift;
    }
    return masks;
}
std::optional<LaneComparison> decodeLaneComparison(uint32_t word) {
    const bool scalar = word & (1u << 28), q = word & (1u << 30);
    const unsigned size = word >> 22 & 3;
    if ((scalar && (!q || size != 3)) || (!q && size == 3)) return {};
    // Compare-to-zero has a fixed Rm field and bit 10 clear.
    switch (word & (word & 0x400 ? 0xaf20fc00u : 0xaf3ffc00u)) {
    case 0x0e209800: case 0x2e208c00: return LaneComparison::Equal;
    case 0x0e208800: case 0x0e203400: return LaneComparison::Greater;
    case 0x2e208800: case 0x0e203c00: return LaneComparison::GreaterEqual;
    case 0x0e20a800: return LaneComparison::Less;
    case 0x2e209800: return LaneComparison::LessEqual;
    case 0x2e203400: return LaneComparison::Higher;
    case 0x2e203c00: return LaneComparison::HigherSame;
    case 0x0e208c00: return LaneComparison::Test;
    default: return {};
    }
}
namespace {
uint64_t logical(unsigned op, uint64_t left, uint64_t right) {
    switch (op) {
    case 0: case 3: return left & right;
    case 1: return left | right;
    case 2: return left ^ right;
    }
    return 0;
}
uint64_t signedDivide(uint64_t left, uint64_t right, unsigned bits) {
    auto n = signedField(left, bits), d = signedField(right, bits);
    if (!d)
        return 0;
    if (n == std::numeric_limits<int64_t>::min() && d == -1)
        return left;
    return uint64_t(n / d);
}
template<class T> T floatingMinMax(State &state, T left, T right, unsigned op) {
    using Int = std::conditional_t<sizeof(T) == 4, uint32_t, uint64_t>;
    using Limits = std::numeric_limits<T>;
    constexpr Int fraction = (Int{1} << (Limits::digits - 1)) - 1;
    constexpr Int exponent = std::bit_cast<Int>(Limits::infinity());
    constexpr Int quiet = (fraction + 1) / 2;
    auto unpack = [&](T &value) {
        Int bits = std::bit_cast<Int>(value);
        if ((state.fpcr & (1u << 24)) && !(bits & exponent) && (bits & fraction)) {
            bits &= ~(exponent | fraction);
            value = std::bit_cast<T>(bits);
            state.fpsr |= 1u << 7; // IDC
        }
        return bits;
    };
    const Int a = unpack(left), b = unpack(right);
    auto isNan = [&](Int bits) { return (bits & exponent) == exponent && (bits & fraction); };
    const bool an = isNan(a), bn = isNan(b);
    const bool as = an && !(a & quiet), bs = bn && !(b & quiet);
    Int result;
    if (as || bs || (an && bn) || ((an || bn) && op < 6)) {
        if (as || bs) state.fpsr |= 1;
        result = state.fpcr & (1u << 25) ? exponent | quiet :
                 (as ? a : bs ? b : an ? a : b) | quiet;
    } else if (an || bn) {
        result = an ? b : a;
    } else if (left == right) {
        result = op & 1 ? a | b : a & b; // Preserve the correct sign for mixed zeros.
    } else {
        const bool takeA = op & 1 ? left < right : left > right;
        result = takeA ? a : b;
    }
    return std::bit_cast<T>(result);
}
template<class T> void floating(State &state, uint32_t word) {
    using Int = std::conditional_t<sizeof(T) == 4, uint32_t, uint64_t>;
    unsigned d = word & 31, n = word >> 5 & 31, m = word >> 16 & 31;
    auto get = [&](unsigned reg) { return std::bit_cast<T>(Int(state.v[reg][0])); };
    if ((word & 0xff203c07) == 0x1e202000) {
        T a = get(n), b = word & 8 ? 0 : get(m);
        state.nzcv = std::isunordered(a, b) ? carry | overflow :
                     a < b ? negative : a == b ? zero | carry : carry;
        return;
    }
    if ((word & 0xffa00c00) == 0x1e200c00) {
        state.v[d] = {Int(state.v[conditionHolds(state.nzcv, word >> 12 & 15) ? n : m][0]), 0};
        return;
    }
    unsigned op = word >> 12 & 15;
    if (op >= 4 && op <= 7) {
        state.v[d] = {std::bit_cast<Int>(floatingMinMax(state, get(n), get(m), op)), 0};
        return;
    }
    T result;
    switch (op) {
    case 0: result = get(n) * get(m); break;
    case 1: result = get(n) / get(m); break;
    case 2: result = get(n) + get(m); break;
    case 3: result = get(n) - get(m); break;
    case 8: result = -(get(n) * get(m)); break; // FNMUL
    default: return;
    }
    state.v[d] = {std::bit_cast<Int>(result), 0};
}
template<class T> void floatingFused(State &state, uint32_t word) {
    using Int = std::conditional_t<sizeof(T) == 4, uint32_t, uint64_t>;
    auto get = [&](unsigned index) { return std::bit_cast<T>(Int(state.v[index & 31][0])); };
    const bool subtract = word & (1u << 15), negate = word & (1u << 21);
    T first = get(word >> 5), second = get(word >> 16), addend = get(word >> 10);
    T result = std::fma(subtract != negate ? -first : first, second, negate ? -addend : addend);
    state.v[word & 31] = {std::bit_cast<Int>(result), 0};
}

// A double represents every float input exactly. Round before converting so
// out-of-range and NaN never enter an undefined host integer conversion.
double roundFloating(double value, unsigned mode) {
    switch (mode) {
    case 1: return std::ceil(value);
    case 2: return std::floor(value);
    case 3: return std::trunc(value);
    case 4: return std::round(value);
    default: return __builtin_roundeven(value);
    }
}
uint64_t floatingToInteger(State &state, double value, unsigned bits, bool sign,
                          unsigned mode, int fractionalBits) {
    if (fractionalBits) value = std::scalbn(value, fractionalBits);
    double converted = roundFloating(value, mode);
    const double bound = sign ? (bits == 64 ? 0x1p63 : 0x1p31)
                              : (bits == 64 ? 0x1p64 : 0x1p32);
    const double minimum = sign ? -bound : 0;
    if (std::isnan(converted) || converted >= bound || converted < minimum) {
        state.fpsr |= 1; // IOC
        if (std::isnan(converted)) return 0;
        if (converted < minimum) return sign ? uint64_t{1} << (bits - 1) : 0;
        return lowMask(bits - sign);
    }
    if (converted != value) state.fpsr |= 16; // IXC
    return sign ? uint64_t(static_cast<int64_t>(converted)) : static_cast<uint64_t>(converted);
}

template<class T> void packedFloating(State &state, uint32_t word) {
    using Int = std::conditional_t<sizeof(T) == 4, uint32_t, uint64_t>;
    using Lanes = std::array<T, 16 / sizeof(T)>;
    const auto left = std::bit_cast<Lanes>(state.v[word >> 5 & 31]);
    const auto right = std::bit_cast<Lanes>(state.v[word >> 16 & 31]);
    const auto old = std::bit_cast<Lanes>(state.v[word & 31]);
    Lanes result{};
    const bool scalar = (word & (1u << 28)) != 0;
    const unsigned lanes = scalar ? 1 : (word >> 30 & 1 ? 16 : 8) / sizeof(T);
    for (unsigned i = 0; i < lanes; ++i) {
        T a = left[i], b = right[i];
        if (word & (1u << 24)) {
            const bool sign = !(word & (1u << 29));
            constexpr unsigned bits = sizeof(T) * 8;
            const int fraction = 2 * bits - (word >> 16 & 127);
            if (word & 0x1000) { // FCVTZS / FCVTZU with a fixed-point destination.
                result[i] = std::bit_cast<T>(Int(floatingToInteger(state, a, bits, sign, 3, fraction)));
            } else { // SCVTF / UCVTF with a fixed-point source.
                const auto value = std::bit_cast<Int>(a);
                const T converted = sign ? T(std::bit_cast<std::make_signed_t<Int>>(value)) : T(value);
                result[i] = std::scalbn(converted, -fraction);
            }
            continue;
        }
        switch (word & 0xbfa0fc00) {
        case 0x0ea0d800: case 0x1ea0d800: // FCMEQ #0
        case 0x0ea0c800: case 0x1ea0c800: // FCMGT #0
        case 0x2ea0c800: case 0x3ea0c800: // FCMGE #0
        case 0x0ea0e800: case 0x1ea0e800: // FCMLT #0
        case 0x2ea0d800: case 0x3ea0d800: // FCMLE #0
        case 0x0e20e400: case 0x1e20e400: // FCMEQ
        case 0x2ea0e400: case 0x3ea0e400: // FCMGT
        case 0x2e20e400: case 0x3e20e400: { // FCMGE
            const unsigned form = word & 0xafa0fc00;
            const bool immediate = (form & 0xfc00) != 0xe400;
            if (immediate) b = 0;
            const bool equal = form == 0x0ea0d800 || form == 0x0e20e400;
            bool matches = false;
            if (std::isnan(a) || std::isnan(b)) {
                constexpr Int quiet = Int(1) << (std::numeric_limits<T>::digits - 2);
                auto signals = [&](T x) { return std::isnan(x) && !(std::bit_cast<Int>(x) & quiet); };
                if (!equal || signals(a) || signals(b)) state.fpsr |= 1;
            } else if (equal) matches = a == b;
            else if (form == 0x0ea0c800 || form == 0x2ea0e400) matches = a > b;
            else if (form == 0x2ea0c800 || form == 0x2e20e400) matches = a >= b;
            else if (form == 0x0ea0e800) matches = a < b;
            else matches = a <= b;
            result[i] = std::bit_cast<T>(matches ? ~Int(0) : Int(0));
            break;
        }
        case 0x0e20d400: result[i] = a + b; break;
        case 0x0ea0d400: result[i] = a - b; break;
        case 0x2e20dc00: result[i] = a * b; break;
        case 0x2e20fc00: result[i] = a / b; break;
        case 0x0e20cc00: result[i] = std::fma(a, b, old[i]); break;
        case 0x0ea0cc00: result[i] = std::fma(-a, b, old[i]); break;
        case 0x2e20d400: {
            const auto &input = i < lanes / 2 ? left : right;
            const auto at = 2 * (i % (lanes / 2));
            result[i] = input[at] + input[at + 1];
            break;
        }
        case 0x3e20d800: result[i] = left[0] + left[1]; break;
        case 0x0ea0f800: result[i] = std::fabs(a); break;
        case 0x2ea0f800: result[i] = -a; break;
        case 0x0e20f400: result[i] = floatingMinMax(state, a, b, 4); break;
        case 0x0ea0f400: result[i] = floatingMinMax(state, a, b, 5); break;
        case 0x0e20c400: result[i] = floatingMinMax(state, a, b, 6); break;
        case 0x0ea0c400: result[i] = floatingMinMax(state, a, b, 7); break;
        case 0x0e209800: result[i] = std::floor(a); break;
        case 0x0e20d800: result[i] = static_cast<T>(std::bit_cast<std::make_signed_t<Int>>(std::bit_cast<Int>(a))); break;
        case 0x2e20d800: result[i] = static_cast<T>(std::bit_cast<Int>(a)); break;
        case 0x0ea0b800: case 0x2ea0b800: {
            const bool sign = (word & (1u << 29)) == 0;
            result[i] = std::bit_cast<T>(Int(floatingToInteger(state, a, sizeof(T) * 8, sign, 3, 0)));
            break;
        }
        }
    }
    state.v[word & 31] = std::bit_cast<std::array<uint64_t, 2>>(result);
}

template<class T> void indexedFloating(State &state, uint32_t word) {
    using Lanes = std::array<T, 16 / sizeof(T)>;
    const auto values = std::bit_cast<Lanes>(state.v[word >> 5 & 31]);
    const auto elements = std::bit_cast<Lanes>(state.v[word >> 16 & 31]);
    const auto old = std::bit_cast<Lanes>(state.v[word & 31]);
    const unsigned index = sizeof(T) == 8 ? (word >> 11 & 1) : ((word >> 10 & 2) | (word >> 21 & 1));
    const T element = elements[index];
    const unsigned count = (word & (1u << 28)) ? 1 : (word & (1u << 30) ? 16 : 8) / sizeof(T);
    Lanes result{};
    for (unsigned i = 0; i < count; ++i) {
        switch (word >> 12 & 15) {
        case 1: result[i] = std::fma(values[i], element, old[i]); break;
        case 5: result[i] = std::fma(-values[i], element, old[i]); break;
        case 9: result[i] = values[i] * element; break;
        }
    }
    state.v[word & 31] = std::bit_cast<std::array<uint64_t, 2>>(result);
}

template<class T> void compareVector(State &state, uint32_t word) {
    using Lanes = std::array<T, 16 / sizeof(T)>;
    using Unsigned = std::make_unsigned_t<T>;
    const auto a = std::bit_cast<Lanes>(state.v[word >> 5 & 31]);
    const auto b = (word & 0x400) ? std::bit_cast<Lanes>(state.v[word >> 16 & 31]) : Lanes{};
    Lanes result{};
    const unsigned bytes = (word & (1u << 28)) || !(word & (1u << 30)) ? 8 : 16;
    auto compare = [&](auto predicate) {
        for (unsigned i = 0; i < bytes / sizeof(T); ++i)
            result[i] = predicate(a[i], b[i]) ? T(-1) : T(0);
    };
    switch (*decodeLaneComparison(word)) {
    case LaneComparison::Equal: compare([](T l, T r) { return l == r; }); break;
    case LaneComparison::Greater: compare([](T l, T r) { return l > r; }); break;
    case LaneComparison::GreaterEqual: compare([](T l, T r) { return l >= r; }); break;
    case LaneComparison::Less: compare([](T l, T r) { return l < r; }); break;
    case LaneComparison::LessEqual: compare([](T l, T r) { return l <= r; }); break;
    case LaneComparison::Higher: compare([](T l, T r) { return Unsigned(l) > Unsigned(r); }); break;
    case LaneComparison::HigherSame: compare([](T l, T r) { return Unsigned(l) >= Unsigned(r); }); break;
    case LaneComparison::Test: compare([](T l, T r) { return (l & r) != 0; }); break;
    }
    state.v[word & 31] = std::bit_cast<std::array<uint64_t, 2>>(result);
}

template<class T> void vectorInteger(State &state, uint32_t word) {
    using Lanes = std::array<T, 16 / sizeof(T)>;
    const auto a = std::bit_cast<Lanes>(state.v[word >> 5 & 31]);
    const auto b = std::bit_cast<Lanes>(state.v[word >> 16 & 31]);
    const auto old = std::bit_cast<Lanes>(state.v[word & 31]);
    Lanes result{};
    const bool wide = (word & (1u << 30)) && !(word & (1u << 28));
    const unsigned lanes = (wide ? 16 : 8) / sizeof(T);
    for (unsigned i = 0; i < lanes; ++i) {
        // Unsigned intermediates preserve lane wrapping even for a host-promoted uint16_t.
        auto l = uint64_t(a[i]), r = uint64_t(b[i]);
        switch (word & 0x2000fc00) {
        case 0x00008400: result[i] = l + r; break;
        case 0x20008400: result[i] = l - r; break;
        case 0x00009c00: result[i] = l * r; break;
        case 0x00009400: result[i] = old[i] + l * r; break;
        case 0x20009400: result[i] = old[i] - l * r; break;
        case 0x00006400: case 0x00006c00: {
            using Signed = std::make_signed_t<T>;
            const auto x = std::bit_cast<Signed>(a[i]), y = std::bit_cast<Signed>(b[i]);
            result[i] = (word & 0x800) ? std::min(x, y) : std::max(x, y);
            break;
        }
        case 0x20006400: result[i] = std::max(a[i], b[i]); break;
        case 0x20006c00: result[i] = std::min(a[i], b[i]); break;
        }
    }
    state.v[word & 31] = std::bit_cast<std::array<uint64_t, 2>>(result);
}

template<class T> void integerToFloating(State &state, unsigned destination, uint64_t value,
                                        unsigned bits, bool sign, int fractionalBits = 0) {
    using Int = std::conditional_t<sizeof(T) == 4, uint32_t, uint64_t>;
    value &= lowMask(bits);
    T result = sign ? T(signedField(value, bits)) : T(value);
    if (fractionalBits) result = std::scalbn(result, -fractionalBits);
    state.v[destination] = {std::bit_cast<Int>(result), 0};
}
template<class T> T atomicUpdate(T *address, unsigned op, T operand, int order) {
    switch (op) {
    case 0: return __atomic_fetch_add(address, operand, order);
    case 1: return __atomic_fetch_and(address, T(~operand), order);
    case 2: return __atomic_fetch_xor(address, operand, order);
    case 3: return __atomic_fetch_or(address, operand, order);
    case 8: return __atomic_exchange_n(address, operand, order);
    }
    T expected = __atomic_load_n(address, __ATOMIC_RELAXED);
    T desired;
    do {
        using Signed = std::make_signed_t<T>;
        const bool smaller = op < 6 ? std::bit_cast<Signed>(operand) < std::bit_cast<Signed>(expected)
                                    : operand < expected;
        desired = smaller == bool(op & 1) ? operand : expected;
    } while (!__atomic_compare_exchange_n(address, &expected, desired, false, order, __ATOMIC_RELAXED));
    return expected;
}
Operation decode(uint32_t word) {
    const auto match = [&](uint32_t mask, uint32_t value) { return (word & mask) == value; };
    auto op = Opcode::Unknown;
    bool last = false;
    if (match(0x1f000000, 0x10000000)) op = Opcode::Address;
    else if (match(0x1f800000, 0x11000000)) op = Opcode::AddImmediate;
    else if (match(0x1f800000, 0x12800000)) op = Opcode::MoveWide;
    else if (match(0x1f800000, 0x12000000)) op = Opcode::LogicalImmediate;
    else if (match(0x1f800000, 0x13000000)) op = Opcode::Bitfield;
    else if (match(0x7fa00000, 0x13800000)) op = Opcode::Extract;
    else if (match(0x1f000000, 0x0b000000)) op = Opcode::AddRegister;
    else if (match(0x1fe0fc00, 0x1a000000)) op = Opcode::AddCarry;
    else if (match(0x1f000000, 0x0a000000)) op = Opcode::LogicalRegister;
    else if (match(0x3fe00800, 0x1a800000)) op = Opcode::ConditionalSelect;
    else if (match(0x3fe00410, 0x3a400000)) op = Opcode::ConditionalCompare;
    else if (match(0x7fe00000, 0x1b000000) || match(0xff600000, 0x9b200000) ||
             match(0xff60fc00, 0x9b407c00)) op = Opcode::Multiply;
    else if (match(0x7fe0e000, 0x1ac04000) &&
             bool(word >> 31) == ((word >> 10 & 3) == 3)) op = Opcode::CRC;
    else if (match(0xffe0fc00, 0x9ac03000)) op = Opcode::PointerAuth; // PACGA
    else if (match(0x7fe00000, 0x1ac00000)) op = Opcode::DivideShift;
    else if (match(0x7fff0000, 0x5ac00000)) op = Opcode::IntegerUnary;
    else if (match(0x7fa0fc00, 0x1e200000)) op = Opcode::FloatingConvert;
    else if (match(0x7fa00000, 0x1e000000)) op = Opcode::FloatingFixedConvert;
    else if (match(0xffa01fe0, 0x1e201000)) op = Opcode::FloatingImmediate;
    else if (match(0xffa07c00, 0x1e204000)) op = Opcode::FloatingUnary;
    else if (match(0xdf3fec00, 0x5e21a800) || match(0xdfbffc00, 0x5e21c800) ||
             match(0xdfbffc00, 0x5e21d800) || match(0xdf80ec00, 0x5f00e400) ||
             match(0xdf80ec00, 0x5f00ec00))
        op = Opcode::FloatingScalarConvert;
    // FCCMP/FCCMPE set bits 11:10 to 01; FCMP/FCMPE use 00 with bits 4:0 as
    // options. The immediate flags are in bits 15:12.
    else if (match(0xffa00c00, 0x1e200400)) op = Opcode::FloatingConditionalCompare;
    else if (match(0xffa08c00, 0x1e200800) || match(0xffa0fc00, 0x1e208800) || match(0xffa03c07, 0x1e202000) ||
             match(0xffa00c00, 0x1e200c00)) op = Opcode::Floating;
    else if (match(0xff800000, 0x1f000000)) op = Opcode::FloatingFused;
    else if (match(0x7c000000, 0x14000000)) op = Opcode::Branch, last = true;
    else if (match(0xfe000000, 0xd6000000)) op = Opcode::BranchRegister, last = true;
    else if (match(0xff000010, 0x54000000)) op = Opcode::ConditionalBranch, last = true;
    else if (match(0x7e000000, 0x34000000)) op = Opcode::CompareBranch, last = true;
    else if (match(0x7e000000, 0x36000000)) op = Opcode::TestBranch, last = true;
    else if (match(0xffe0001f, 0xd4000001)) op = Opcode::Supervisor, last = true;
    else if (match(0x3b000000, 0x18000000)) op = Opcode::LoadLiteral;
    else if (match(0x3fbffc00, 0x089ffc00) || match(0x3ffffc00, 0x38bfc000) ||
             match(pairCompareMask, pairCompareValue) ||
             match(0x3f200c00, 0x19000000) ||
             match(0x3fa07c00, 0x08007c00) ||
             match(0x3fa07c00, 0x08a07c00) ||
             match(0x3f200c00, 0x38200000)) op = Opcode::Atomic;
    else if (match(0xff200400, 0xf8200400)) op = Opcode::LoadAuth;
    else if (match(0x3b000000, 0x39000000) || match(0x3b000000, 0x38000000)) op = Opcode::LoadStore;
    else if (match(0x3a000000, 0x28000000)) op = Opcode::LoadPair;
    else if (match(0xbf200000, 0x0c000000) && ((word >> 23 & 1) || !(word >> 16 & 31)))
        op = Opcode::VectorStructure;
    else if (match(0xbf40d000, 0x0d40c000) && ((word >> 23 & 1) || !(word >> 16 & 31)))
        op = Opcode::VectorReplicate;
    else if (match(0xbf000000, 0x0d000000) && ((word >> 23 & 1) || !(word >> 16 & 31)) &&
             ((word >> 14 & 3) == 0 || ((word >> 14 & 3) == 1 && !(word & 0x400)) ||
              ((word >> 14 & 3) == 2 && (!(word & 0xc00) || (word & 0x1c00) == 0x400))))
        op = Opcode::VectorLaneStructure;
    else if ((match(0x9f80fc00, 0x0f00e400) || match(0x9f80fc00, 0x0f00fc00)) &&
             (word >> 16 & 127) >= 32 && ((word & (1u << 30)) || !(word & (1u << 22))))
        op = Opcode::PackedFloating;
    else if ((match(0xafbffc00, 0x0ea0d800) || match(0x8fbffc00, 0x0ea0c800) ||
              match(0xafbffc00, 0x0ea0e800) || match(0xafbffc00, 0x2ea0d800) ||
              match(0xafa0fc00, 0x0e20e400) || match(0xaf20fc00, 0x2e20e400)) &&
             ((word >> 30 & 1) || (!(word & (1u << 22)) && !(word & (1u << 28)))))
        op = Opcode::PackedFloating;
    else if ((match(0xbf20fc00, 0x0e20d400) || match(0xbfa0fc00, 0x2e20dc00) ||
              match(0xbf20fc00, 0x0e20cc00) || match(0xbfa0fc00, 0x2e20d400) ||
              match(0xffbffc00, 0x7e30d800) || match(0x9fbffc00, 0x0ea0f800) ||
              match(0xbfa0fc00, 0x2e20fc00) || match(0xbf20fc00, 0x0e20c400) ||
              match(0xbf20fc00, 0x0e20f400) ||
              match(0xbfbffc00, 0x0e219800) || match(0x9fbffc00, 0x0ea1b800) ||
              match(0x9fbffc00, 0x0e21d800)) &&
             ((word >> 30 & 1) || !(word >> 22 & 1))) op = Opcode::PackedFloating;
    else if (match(0xbfffec00, 0x0e616800) ||
             (match(0xbf3ffc00, 0x0e212800) && (word >> 22 & 3) < 3)) op = Opcode::VectorNarrowWiden;
    else if ((match(0x8f3ffc00, 0x0e214800) || match(0xaf3ffc00, 0x2e212800)) &&
             (word >> 22 & 3) < 3 && (!(word & (1u << 28)) || (word & (1u << 30))))
        op = Opcode::VectorSaturatingNarrow;
    else if (match(0x9ff80c00, 0x0f000400)) op = Opcode::VectorImmediate;
    else if (match(0x9fc0fc00, 0x0f00a400) && (word >> 16 & 0x38))
        op = Opcode::VectorWidenShift;
    else if (match(0x9f20cc00, 0x0e200000) && (word >> 22 & 3) < 3)
        op = Opcode::VectorWideAdd;
    else if ((match(0x9f20fc00, 0x0e20c000) || match(0x9f20dc00, 0x0e208000)) &&
             (word >> 22 & 3) < 3) op = Opcode::VectorWideMultiply;
    else if (match(0xbf20fc00, 0x0e20e000) && ((word >> 22 & 3) == 0 || (word >> 22 & 3) == 3))
        op = Opcode::PolynomialMultiply;
    else if (((word & 0xbf80fc00) == 0x2f009400 || (word & 0xbf80fc00) == 0x2f009c00 ||
             (word & 0xbf80fc00) == 0x0f009400 || (word & 0xbf80fc00) == 0x0f009c00 ||
             (word & 0xbf80fc00) == 0x2f008400 || (word & 0xbf80fc00) == 0x2f008c00) &&
             (word >> 16 & 0x38))
        op = Opcode::VectorSaturatingNarrowShift;
    else if (match(0xbfc0f400, 0x0f008400) && (word >> 16 & 0x38))
        op = Opcode::VectorNarrowShift;
    else if ((match(0x8f80cc00, 0x0f000400) || match(0x8f80fc00, 0x0f005400) ||
              match(0xaf80fc00, 0x2f004400)) &&
             (word >> 19 & 15) && ((word >> 28 & 1)
                ? (word & (1u << 30)) && (word & (1u << 22))
                : (word >> 30 & 1) || !(word & (1u << 22)))) op = Opcode::VectorImmediateShift;
    else if (match(0xfffffc00, 0x5ef1b800) ||
             (match(0xbf20fc00, 0x0e20bc00) && ((word >> 30 & 1) || (word >> 22 & 3) != 3)))
        op = Opcode::VectorPairAdd;
    else if (match(0xffffcc00, 0x4e284800)) op = Opcode::AesRound;
    else if (match(0xffffec00, 0x5e280800) || match(0xffe0cc00, 0x5e000000))
        op = Opcode::Sha1;
    else if (match(0xfffffc00, 0x5e282800) || match(0xffe0ec00, 0x5e004000) ||
             match(0xffe0fc00, 0x5e006000)) op = Opcode::Sha256;
    else if (match(0xffc08000, 0xce000000)) op = Opcode::VectorThreeInputBits;
    else if (match(0x8f20dc00, 0x0e200c00) && ((word & (1u << 28)) ? bool(word & (1u << 30)) :
             ((word >> 22 & 3) != 3 || (word & (1u << 30))))) op = Opcode::VectorSaturatingAdd;
    else if (match(0x9f20cc00, 0x0e200400) && (word >> 22 & 3) < 3 &&
             (word >> 12 & 3) != 3) op = Opcode::VectorHalving;
    else if (match(0x8f20fc00, 0x0e20b400) && ((word >> 22 & 3) == 1 || (word >> 22 & 3) == 2) &&
             (!(word & (1u << 28)) || (word & (1u << 30)))) op = Opcode::VectorDoubleMultiplyHigh;
    else if (match(0xbffffc00, 0x0e205800)) op = Opcode::VectorCountBits;
    else if (match(0x9f3fbc00, 0x0e202800) && (word >> 22 & 3) < 3) op = Opcode::VectorWidenPairAdd;
    else if ((match(0x9f20f400, 0x0e207400) || match(0x9f20dc00, 0x0e205000)) &&
             (word >> 22 & 3) < 3) op = Opcode::VectorAbsoluteDifference;
    else if (match(0xbffffc00, 0x2e605800)) op = Opcode::VectorReverseBits;
    else if (match(0xbffffc00, 0x2e205800)) op = Opcode::VectorNot;
    else if (match(0xbfe08c00, 0x0e000000)) op = Opcode::VectorTableLookup;
    else if ((match(0x9f3ffc00, 0x0e20b800) && ((word >> 30 & 1) || (word >> 22 & 3) != 3)) ||
             match(0xdffffc00, 0x5ee0b800)) op = Opcode::VectorAbsNeg;
    else if ((match(0xbf3ffc00, 0x0e200800) && (word >> 22 & 3) < 3) ||
             (match(0xbf3ffc00, 0x2e200800) && (word >> 22 & 3) < 2) ||
             match(0xbffffc00, 0x0e201800)) op = Opcode::VectorReverse;
    else if (match(0xbfe08400, 0x2e000000) && ((word >> 30 & 1) || !(word >> 14 & 1)))
        op = Opcode::VectorExtract;
    else if ((match(0xbf3ffc00, 0x0e31b800) || match(0x9f3ffc00, 0x0e303800)) &&
             (word >> 22 & 3) < ((word >> 30 & 1) ? 3u : 2u)) op = Opcode::VectorSum;
    else if (match(0x9f3efc00, 0x0e30a800) &&
             (word >> 22 & 3) < ((word >> 30 & 1) ? 3u : 2u)) op = Opcode::VectorMinMax;
    else if (match(0xffe08400, 0x6e000400) || match(0x9fe08400, 0x0e000400) ||
             match(0xffe0fc00, 0x5e000400))
        op = Opcode::VectorCopy;
    else if ((match(0x9f20ec00, 0x0e204400) && ((word >> 30 & 1) || (word >> 22 & 3) != 3)) ||
             match(0xdfe0ec00, 0x5ee04400)) op = Opcode::VectorShift;
    else if ((word & 0xbf20fc00) == 0x2e201c00 && (word >> 22 & 3))
        op = Opcode::VectorInsertBits;
    else if (((word & 0xff00f000) == 0x4f008000 || (word & 0xff00f000) == 0x6f000000 ||
              (word & 0xff00f000) == 0x6f004000) && ((word >> 22) & 3) < 3)
        op = Opcode::VectorIndexedMultiply;
    else if (match(0x9f20fc00, 0x0e201c00)) op = Opcode::VectorLogical;
    else if ((match(0xaf80f400, 0x0f801000) || match(0xaf80f400, 0x0f805000) ||
              match(0xaf80f400, 0x0f809000)) &&
             (!(word & (1u << 28)) || (word & (1u << 30))) &&
             (!(word & (1u << 22)) || ((word & (1u << 30)) && !(word & (1u << 21)))))
        op = Opcode::IndexedFloating;
    else if (match(0xbfbffc00, 0x2e218800) && ((word >> 30 & 1) || !(word >> 22 & 1)))
        op = Opcode::VectorRoundAway;
    else if (decodeLaneComparison(word)) op = Opcode::VectorCompare;
    else if ((match(0x9f20fc00, 0x0e208400) && ((word >> 30 & 1) || (word >> 22 & 3) != 3)) ||
             match(0xdfe0fc00, 0x5ee08400) ||
             ((match(0xbf20fc00, 0x0e209c00) || match(0x9f20fc00, 0x0e209400) ||
               match(0x9f20f400, 0x0e206400)) &&
              (word >> 22 & 3) != 3)) op = Opcode::VectorInteger;
    else if (match(0xffa0fc00, 0x7ea0d400) ||
             (match(0xbfa0fc00, 0x2ea0d400) && ((word >> 30 & 1) || !(word >> 22 & 1))))
        op = Opcode::FloatingAbsDifference;
    else if (match(0xbf208c00, 0x0e000800) && ((word >> 12) & 3) &&
             ((word >> 30 & 1) || (word >> 22 & 3) != 3)) op = Opcode::VectorPermute;
    else if (match(0xffffffe0, 0xd53bd060) || match(0xffdfffc0, 0xd51b4400) ||
             match(0xffffffc0, 0xd53be000) || match(0xffffffe0, 0xd53be040) ||
             match(0xffdfffe0, 0xd51b4200))
        op = Opcode::SystemRegister;
    else if ((match(0xffff8000, 0xdac10000) && ((word >> 10 & 31) < 8 ||
                  ((word >> 10 & 31) < 18 && (word >> 5 & 31) == 31))) ||
             (match(0xfffff01f, 0xd503201f) && pointerAuthHint(word))) op = Opcode::PointerAuth;
    else if (match(0xfffff01f, 0xd503201f)) op = Opcode::Hint;
    else if (match(0xfffff0ff, 0xd503305f) ||
             match(0xfffff0ff, 0xd503309f) || match(0xfffff0ff, 0xd50330bf) ||
             word == 0xd5033fdf) op = Opcode::Hint;
    else last = true;
    return {op, word, last};
}
} // namespace

void executePackedFloating(State *state, uint32_t word) {
    if (word >> 22 & 1) packedFloating<double>(*state, word);
    else packedFloating<float>(*state, word);
}

uint64_t truncateFloatToSignedInteger(State *state, uint32_t word) {
    const unsigned bits = word >> 31 ? 64 : 32;
    const uint64_t source = state->v[word >> 5 & 31][0];
    const double value = word & (1u << 22) ? std::bit_cast<double>(source)
                                          : std::bit_cast<float>(uint32_t(source));
    return floatingToInteger(*state, value, bits, true, 3, 0) & lowMask(bits);
}

thread_local Cpu *Cpu::running_ = nullptr;
static constexpr unsigned jitThreshold = 4;
Cpu::Cpu() : owner_(std::make_unique<Process>()), process_(*owner_),
             threadPort_(mine_pthread_main_port) {
    dataRanges_.reservations = &process_.reservations;
    if (const char *option = std::getenv("MINE_ARM64_JIT"))
        jit_ = std::strcmp(option, "0") != 0;
    metrics_ = std::getenv("MINE_ARM64_METRICS") != nullptr;
    if (const char *budget = std::getenv("MINE_ARM64_CHAIN_BUDGET"))
        if (unsigned long value = std::strtoul(budget, nullptr, 10); value >= 8 && value <= 1000000)
            chainBudgetLimit_ = uint32_t(value);
    process_.processors.push_back(this);
}
Cpu::Cpu(Process &process, uint32_t threadPort) : process_(process), threadPort_(threadPort) {
    dataRanges_.reservations = &process_.reservations;
    jit_ = process_.processors.front()->jit_;
    metrics_ = process_.processors.front()->metrics_;
    chainBudgetLimit_ = process_.processors.front()->chainBudgetLimit_;
}
void Cpu::enablePointerAuthentication() {
    auto &keys = process_.pointerKeys.emplace();
    auto *destination = reinterpret_cast<uint8_t *>(&keys);
    size_t remaining = sizeof(keys);
    while (remaining) {
        const ssize_t count = ::getrandom(destination, remaining, 0);
        if (count < 0 && errno == EINTR) continue;
        if (count <= 0) {
            process_.pointerKeys.reset();
            throw Error("arm64_pointer_keys", "unable to initialize ARM64 pointer authentication keys", "host");
        }
        destination += count;
        remaining -= size_t(count);
    }
}
uint64_t Cpu::signPointer(unsigned key, uint64_t pointer, uint64_t modifier) const noexcept {
    if (!process_.pointerKeys) return pointer;
    const uint64_t original = unsignedPointer(pointer);
    const uint64_t invalid = invalidPointer(original, key);
    if (pointer != original) return invalid;
    const uint64_t code = pointerCode((*process_.pointerKeys)[key], original, modifier);
    uint64_t signedPointer = (original & ~pointerCodeMask) | (code & pointerCodeMask);
    // Canonical and poisoned addresses must fail authentication.
    if (signedPointer == original || signedPointer == invalidPointer(original, 0) ||
        signedPointer == invalidPointer(original, 1))
        signedPointer ^= uint64_t{1} << 48;
    return signedPointer;
}
std::optional<uint64_t> Cpu::authenticatePointer(unsigned key, uint64_t pointer, uint64_t modifier) const noexcept {
    if (!process_.pointerKeys) return pointer;
    const uint64_t original = unsignedPointer(pointer);
    if (pointer != signPointer(key, original, modifier)) return std::nullopt;
    return original;
}
void Cpu::pointerAuth(State &state, uint32_t word) const noexcept {
    const unsigned destination = word & 31;
    const unsigned source = word >> 5 & 31;
    if ((word & 0xffe0fc00) == 0x9ac03000) {
        const auto code = process_.pointerKeys
                              ? pointerCode((*process_.pointerKeys)[4], reg(state, source),
                                            reg(state, word >> 16 & 31, true))
                              : 0;
        set(state, destination, code & 0xffffffff00000000ull, 64);
        return;
    }
    if (!process_.pointerKeys) return;
    const auto change = [&](unsigned target, unsigned key, uint64_t modifier, bool authenticate) {
        const uint64_t value = reg(state, target);
        const uint64_t result = authenticate ? authenticatePointer(key, value, modifier)
                                                    .value_or(invalidPointer(unsignedPointer(value), key))
                                             : signPointer(key, value, modifier);
        set(state, target, result, 64);
    };
    if ((word & 0xffff8000) == 0xdac10000) {
        const unsigned form = word >> 10 & 31;
        if (form >= 16)
            set(state, destination, unsignedPointer(reg(state, destination)), 64);
        else
            change(destination, form & 3, form & 8 ? 0 : reg(state, source, true), form & 4);
        return;
    }
    const unsigned hint = word >> 5 & 127;
    if (hint == 7) state.x[30] = unsignedPointer(state.x[30]);
    else if (hint < 24) change(17, hint >> 1 & 1, state.x[16], hint & 4);
    else change(30, hint >> 1 & 1, hint & 1 ? state.sp : 0, hint & 4);
}
void Cpu::nativePointerAuth(State *state, uint32_t word) noexcept {
    running_->pointerAuth(*state, word);
}
std::optional<uint64_t> Cpu::authenticatedTarget(const State &state, uint32_t word) const noexcept {
    const bool isReturn = authenticatedReturn(word);
    const uint64_t target = isReturn ? state.x[30] : reg(state, word >> 5 & 31);
    const uint64_t modifier = isReturn ? state.sp : (word & (1u << 24) ? reg(state, word & 31, true) : 0);
    return authenticatePointer(word >> 10 & 1, target, modifier);
}
uint64_t Cpu::nativeAuthenticatedTarget(State *state, uint32_t word) noexcept {
    // Address zero cannot execute. Return it to the checked dispatcher for
    // the same authentication fault and architectural state as cold execution.
    return running_->authenticatedTarget(*state, word).value_or(0);
}
uint64_t Cpu::nativeAuthenticatedLoadBase(State *state, uint32_t word) noexcept {
    return running_->authenticatePointer(2 + (word >> 23 & 1), reg(*state, word >> 5 & 31, true), 0).value_or(0);
}
Cpu &Cpu::current() {
    return running_ && &running_->process_ == &process_ ? *running_ : *this;
}
void Cpu::report() const {
    if (metrics_)
        std::fprintf(stderr,
            "{\"event\":\"arm64_translation\",\"decoded_blocks\":%llu,"
            "\"compiled_blocks\":%u,\"native_executions\":%llu,"
            "\"native_memory_misses\":%llu,\"shared_leases\":%llu,"
            "\"exclusive_leases\":%llu,\"shared_host_calls\":%llu,"
            "\"sat_narrow_ops\":%llu,\"immediate_shift_ops\":%llu,"
            "\"indexed_mul_ops\":%llu,\"break_cold\":%llu,\"break_exclusive\":%llu,"
            "\"break_interpreter\":%llu}\n",
            static_cast<unsigned long long>(decoded_), process_.compiled,
            static_cast<unsigned long long>(nativeExecutions_),
            static_cast<unsigned long long>(nativeMemoryMisses_),
            static_cast<unsigned long long>(sharedLeases_),
            static_cast<unsigned long long>(exclusiveLeases_),
            static_cast<unsigned long long>(sharedHostCalls_),
            static_cast<unsigned long long>(process_.satNarrowOps.load()),
            static_cast<unsigned long long>(process_.shiftInsertOps.load()),
            static_cast<unsigned long long>(process_.indexedMulOps.load()),
            static_cast<unsigned long long>(breakCold_),
            static_cast<unsigned long long>(breakExclusive_),
            static_cast<unsigned long long>(breakInterpreter_));
}
void Cpu::addRegion(uint64_t address, uint64_t size, unsigned access) {
    if (!size || !address || size > UINT64_MAX - address || (access & ~7u))
        throw Error("arm64_memory", "invalid ARM64 memory region");
    uint64_t end = address + size;
    auto &memory = process_.memory;
    auto next = memory.lower_bound(address);
    if ((next != memory.end() && next->first < end) ||
        (next != memory.begin() && std::prev(next)->second.end > address))
        throw Error("arm64_memory", "overlapping ARM64 memory at " + hex(address));
    memory.emplace_hint(next, address, Region{address, end, access});
}
void Cpu::removeRegion(uint64_t address) {
    auto &memory = process_.memory;
    if (auto item = memory.find(address); item != memory.end()) {
        size_t size = item->second.end - address;
        for (auto *cpu : process_.processors)
            cpu->invalidateData(address, size);
        if (item->second.access & Execute)
            clearTranslations(address, size);
        memory.erase(item);
    }
}
void Cpu::invalidateData(uint64_t address, size_t length) {
    if (!length) return;
    const auto end = address + length;
    const auto overlaps = [=](const auto &range) {
        return range.start < end && range.end > address;
    };
    if (exclusive_.size && exclusive_.address >= address && exclusive_.address < end)
        clearExclusive();
    if (overlaps(recentDataRegion_)) recentDataRegion_ = {};
    for (auto *cache : {&dataRanges_.read, &dataRanges_.write})
        for (auto &range : *cache)
            if (overlaps(range)) range = {};

    constexpr size_t pageSlots = std::tuple_size_v<DataRanges::Pages>;
    static_assert(pageSlots == 64);
    const auto firstPage = address >> DataRanges::pageShift;
    const auto count = ((end - 1) >> DataRanges::pageShift) - firstPage + 1;
    const uint64_t slots = count >= pageSlots ? UINT64_MAX
        : std::rotl((uint64_t{1} << count) - 1, int(firstPage & (pageSlots - 1)));
    const auto invalidatePages = [&](DataRanges::Pages &pages, uint64_t &spanning) {
        uint64_t pending = slots | spanning;
        while (pending) {
            const auto index = std::countr_zero(pending);
            pending &= pending - 1;
            if (!overlaps(pages[index])) continue;
            pages[index] = {};
            spanning &= ~(uint64_t{1} << index);
        }
    };
    invalidatePages(dataRanges_.readPages, dataRanges_.spanningReadPages);
    invalidatePages(dataRanges_.writePages, dataRanges_.spanningWritePages);
}
void Cpu::invalidateTranslations(uint64_t address, size_t length) {
    for (auto *cpu : process_.processors)
        cpu->invalidateData(address, length);
    clearTranslations(address, length);
}
void Cpu::clearTranslations(uint64_t address, size_t length) {
    auto &blocks = process_.blocks;
    const uint64_t end = address + length; // VM APIs checked this interval before updating it.
    if (!length || end <= process_.decodedStart || address >= process_.decodedEnd)
        return;
    bool erased = false;
    for (auto entry = blocks.begin(); entry != blocks.end();) {
        if (entry->first < end && entry->second.end > address) {
            if (entry->second.native) {
                process_.code.unlink(entry->first);
                --process_.compiled;
            }
            entry = blocks.erase(entry);
            erased = true;
        } else {
            ++entry;
        }
    }
    if (erased) {
        // Data-only mapping changes leave native chains intact. Real code
        // invalidation rebuilds the table while execution is still exclusive,
        // so surviving translations do not permanently lose their edges.
        clearEdges();
        process_.decodedStart = UINT64_MAX;
        process_.decodedEnd = 0;
        for (const auto &[pc, block] : blocks) {
            process_.decodedStart = std::min(process_.decodedStart, pc);
            process_.decodedEnd = std::max(process_.decodedEnd, block.end);
            publishEdge(pc, block.native);
        }
        for (auto *cpu : process_.processors)
            cpu->recentBlocks_ = {};
        if (!process_.compiled) {
            for (auto &call : process_.calls) call.trampoline = nullptr;
            process_.code.reset();
        }
        publishHostCallEdges();
    }
}
void Cpu::captureCallers(std::span<uint64_t> callers) const {
    callers.front() = state_.x[30];
    uint64_t fp = state_.x[29];
    for (size_t index = 1; index < callers.size(); ++index) {
        if (!fp || (fp & 7)) break;
        Region mapping{};
        auto next = process_.memory.upper_bound(fp);
        if (next != process_.memory.begin() && fp < std::prev(next)->second.end)
            mapping = std::prev(next)->second;
        else if (!translated_vm_region(fp, mapping.start, mapping.end, mapping.access))
            break;
        uint64_t frame[2];
        if (!(mapping.access & Read) || fp >= mapping.end || mapping.end - fp < sizeof(frame)) break;
        std::memcpy(frame, reinterpret_cast<const void *>(fp), sizeof(frame));
        callers[index] = frame[1];
        if (frame[0] <= fp) break;
        fp = frame[0];
    }
}
Cpu::Region Cpu::region(uint64_t address, size_t size, unsigned access, bool fetch) {
    auto &memory = process_.memory;
    auto next = memory.upper_bound(address);
    if (next != memory.begin()) {
        const auto &item = std::prev(next)->second;
        if (address < item.end && size <= item.end - address && (item.access & access) == access)
            return item;
    }
    Region mapping{};
    if (translated_vm_range(address, size, access, mapping.start, mapping.end, mapping.access))
        return mapping;
    // execute() advances state_.pc before running the instruction, so the
    // instruction that faulted is the previous word, not the current pc.
    const uint64_t faultingPc = state_.pc >= 4 ? state_.pc - 4 : state_.pc;
    std::string detail = "ARM64 access at " + hex(address) + " (PC " + hex(faultingPc) + ")";
    if (std::getenv("MINE_TRACE_FAULTS")) {
        if (activeHostCall_) detail += " host=" + std::string(activeHostCall_);
        detail += " bytes=" + std::to_string(size) + " x0=" + hex(state_.x[0]) + " x1=" + hex(state_.x[1]) +
                  " x2=" + hex(state_.x[2]) + " x3=" + hex(state_.x[3]) +
                  " lr=" + hex(state_.x[30]) + " sp=" + hex(state_.sp);
        for (unsigned index : {0u, 1u}) {
            const uint64_t argument = state_.x[index];
            Region available{};
            auto containing = memory.upper_bound(argument);
            const bool local = containing != memory.begin() && argument < std::prev(containing)->second.end;
            if (local)
                available = std::prev(containing)->second;
            else if (!translated_vm_region(argument, available.start, available.end, available.access))
                available = {};
            detail += " x" + std::to_string(index) + "_range=";
            detail += available.end ? hex(available.start) + "-" + hex(available.end) : "unmapped";
            if (available.end && size > available.end - argument) {
                Region adjacent{};
                if (auto it = memory.find(available.end); it != memory.end())
                    adjacent = it->second;
                else
                    translated_vm_region(available.end, adjacent.start, adjacent.end, adjacent.access);
                detail += local ? "(cpu)" : "(vm)";
                if (adjacent.end)
                    detail += " next=" + hex(adjacent.start) + "-" + hex(adjacent.end) +
                        "/" + std::to_string(adjacent.access);
            }
        }
        std::array<uint64_t, 12> callers{};
        captureCallers(callers);
        detail += " callers=";
        for (auto caller : callers) {
            if (!caller) break;
            detail += hex(caller) + ",";
        }
        // objc_msgSend keeps the selector in x1; a mapped selector name makes
        // the fault report actionable without a guest-side debugger.
        Region selectorRegion{}, nameRegion{};
        uint64_t selector = 0;
        if (translated_vm_region(state_.x[1], selectorRegion.start, selectorRegion.end,
                                 selectorRegion.access) &&
            (selectorRegion.access & Read) && selectorRegion.end - state_.x[1] >= sizeof(selector)) {
            std::memcpy(&selector, reinterpret_cast<const void *>(state_.x[1]), sizeof(selector));
            if (selector &&
                translated_vm_region(selector, nameRegion.start, nameRegion.end, nameRegion.access) &&
                (nameRegion.access & Read)) {
                char name[96]{};
                const size_t room = std::min(sizeof(name) - 1,
                                             size_t(nameRegion.end - selector));
                std::memcpy(name, reinterpret_cast<const void *>(selector), room);
                detail += " sel=" + std::string(name);
            }
        }
    }
    throw Error(fetch ? "arm64_instruction_address" : "arm64_data_address", detail, "program");
}
void Cpu::read(uint64_t address, void *destination, size_t size) {
    if (size)
        std::memcpy(destination, readable(address, size), size);
}
void Cpu::checkDataRange(DataRanges::Cache &cache, uint64_t address, size_t size, unsigned access) {
    auto match = [&](const CheckedRange &range) {
        return address >= range.start && address < range.end && size <= range.end - address;
    };
    if (match(cache.front())) return;
    auto &pages = access == Read ? dataRanges_.readPages : dataRanges_.writePages;
    auto &spanning = access == Read ? dataRanges_.spanningReadPages : dataRanges_.spanningWritePages;
    const auto slotIndex = (address >> DataRanges::pageShift) & (pages.size() - 1);
    auto &slot = pages[slotIndex];
    auto hit = std::find_if(cache.begin() + 1, cache.end(), match);
    if (hit == cache.end()) {
        hit = cache.end() - 1;
        if (!match(slot)) {
            auto &mapped = recentDataRegion_;
            if ((mapped.access & access) != access || address < mapped.start ||
                address >= mapped.end || size > mapped.end - address)
                mapped = region(address, size, access);
            slot = {mapped.start, mapped.end};
        }
        *hit = slot;
    }
    slot = *hit;
    const auto slotBit = uint64_t{1} << slotIndex;
    if ((slot.start >> DataRanges::pageShift) == ((slot.end - 1) >> DataRanges::pageShift))
        spanning &= ~slotBit;
    else
        spanning |= slotBit;
    std::rotate(cache.begin(), hit, hit + 1);
}
const void *Cpu::readable(uint64_t address, size_t size) {
    checkDataRange(dataRanges_.read, address, size, Read);
    return reinterpret_cast<const void *>(address);
}
std::string_view Cpu::cString(uint64_t address) {
    const auto *text = static_cast<const char *>(readable(address, 1));
    const size_t remaining = dataRanges_.read.front().end - address;
    const auto *end = static_cast<const char *>(std::memchr(text, 0, remaining));
    if (!end)
        throw Error("arm64_data_address", "unterminated ARM64 string at " + hex(address), "program");
    return {text, size_t(end - text)};
}
void *Cpu::writable(uint64_t address, size_t size) {
    checkDataRange(dataRanges_.write, address, size, Write);
    invalidateReservations(address, size);
    return reinterpret_cast<void *>(address);
}
void Cpu::invalidateReservations(uint64_t address, size_t size) {
    if (size && process_.reservations.load(std::memory_order_acquire))
        for (auto *cpu : process_.processors) {
            if (!cpu->exclusive_.size.load(std::memory_order_acquire)) continue;
            const auto granule = cpu->exclusive_.address.load(std::memory_order_relaxed) & ~uint64_t(reservationGranule - 1);
            if (address < granule + reservationGranule && granule < address + size)
                cpu->clearExclusive();
        }
}
void Cpu::write(uint64_t address, const void *source, size_t size) {
    if (size)
        std::memcpy(writable(address, size), source, size);
}
bool Cpu::hasBoundHostCall(uint64_t address) const noexcept {
    return address >= hostCallBase && !(address & 3) && (address - hostCallBase) / 4 < process_.calls.size();
}
uint64_t Cpu::bindHostCall(HostCall function, std::string_view name) {
    auto &calls = process_.calls;
    // Tokens live outside mapped user-space and can only be used by branch,
    // with the guest return address still in x30.
    uint64_t token = hostCallBase + calls.size() * 4;
    auto [it, inserted] = process_.callTokens.try_emplace(function, token);
    if (!inserted) return it->second;
    try {
        // Only these typed runtime.cpp handlers may execute under a shared
        // lease. They validate guest memory without allocation, blocking,
        // loader access, guest callbacks or withoutExecutionLock(). Keep that
        // contract when extending a handler; all other host calls stay exclusive.
        static const BoundHostCall shared[] = {
            // Uncontended mutex lock/trylock/unlock never block, so they can
            // run under the shared lease; a contended lock reports retry and
            // the dispatcher repeats it on the exclusive path.
            {hostCall("_mine_host_arm64_mutex"), HostCallAccess::Mutex},
            // Small/medium slab malloc/calloc/free never touch process_.memory
            // once a chunk exists; chunk growth or large allocations return
            // trySharedRetry to fall back to the exclusive path cleanly.
            {hostCall("_mine_host_arm64_malloc"), HostCallAccess::TryShared},
            {hostCall("_mine_host_arm64_calloc"), HostCallAccess::TryShared},
            {hostCall("_mine_host_arm64_free"), HostCallAccess::TryShared},
            {hostCall("_mine_host_arm64_malloc_size"), HostCallAccess::TryShared},
            {hostCall("_mine_host_arm64_malloc_good_size"), HostCallAccess::Shared},
            // Clock reads validate their two scalar outputs and never block on
            // the execution lock, guest callbacks or allocation.
            {hostCall("_mine_host_arm64_clock"), HostCallAccess::Shared},
            {hostCall("_mine_host_arm64_memcpy"), HostCallAccess::MemoryCopy},
            {hostCall("_mine_host_arm64_memmove"), HostCallAccess::MemoryMove},
            {hostCall("_mine_host_arm64_memset"), HostCallAccess::MemorySet},
            {hostCall("_mine_host_arm64_memcmp"), HostCallAccess::MemoryCompare},
            {hostCall("_mine_host_arm64_strlen"), HostCallAccess::StringLength},
        };
        const auto found = std::find_if(std::begin(shared), std::end(shared),
                                        [=](const auto &call) { return call.function == function; });
        const auto access = found == std::end(shared) ? HostCallAccess::Exclusive : found->access;
        const uint32_t callIndex = uint32_t(calls.size());
        void *trampoline = nullptr;
        static const bool noEdges = std::getenv("MINE_ARM64_NO_EDGES") != nullptr;
        if (!noEdges && access != HostCallAccess::Exclusive) {
            trampoline = NativeBlock::compileHostCallTrampoline(
                process_.code, callIndex, &Cpu::fastSharedHostCall, &process_.edges);
        }
        calls.push_back({function, access, std::string(name), trampoline});
        if (trampoline) {
            process_.code.publishLink(token, trampoline);
            auto &entry = process_.edges.entries[EdgeTable::slot(token)];
            entry.code.store(trampoline, std::memory_order_relaxed);
            entry.pc.store(token, std::memory_order_release);
        }
    } catch (...) {
        process_.callTokens.erase(it);
        throw;
    }
    return token;
}
uint64_t Cpu::load(uint64_t address, unsigned size) {
    uint64_t result = 0;
    read(address, &result, size);
    return result;
}
void Cpu::store(uint64_t address, unsigned size, uint64_t value) {
    write(address, &value, size);
}
void Cpu::setStack(uint64_t address) {
    if (address & 15 || address < 16)
        throw Error("arm64_stack", "ARM64 stack is not 16-byte aligned");
    region(address - 16, 16, Write);
    stack_ = address;
    state_.sp = address;
}
uint64_t Cpu::call(uint64_t entry, std::span<const uint64_t> arguments) {
    if (arguments.size() > 8 || !stack_)
        throw Error("arm64_call", "invalid ARM64 call frame");
    if (exited())
        return exitCode();
    std::unique_lock lock(process_.execution, std::defer_lock);
    const bool independentThread = !running_ && process_.threaded.load(std::memory_order_acquire);
    if (independentThread) lock.lock();
    // Constructors and callbacks reached through a host adapter may run
    // while the caller's translated stack frame is live.
    struct Restore {
        State &state;
        State saved;
        std::unique_lock<std::shared_mutex> &lock;
        bool &needsLock;
        ~Restore() {
            if (needsLock && !lock.owns_lock()) lock.lock();
            state = saved;
        }
    };
    bool needsLock = independentThread;
    Restore restore{state_, state_, lock, needsLock};
    state_ = {};
    state_.sp = restore.saved.sp ? restore.saved.sp : stack_;
    state_.pc = entry;
    state_.x[30] = returnAddress;
    state_.fpcr = restore.saved.fpcr;
    state_.fpsr = restore.saved.fpsr;
    for (size_t i = 0; i < arguments.size(); ++i)
        state_.x[i] = arguments[i];
    if (lock.owns_lock()) lock.unlock();
    try {
        run();
    } catch (...) {
        needsLock |= !running_ && process_.threaded.load(std::memory_order_acquire);
        throw;
    }
    needsLock |= !running_ && process_.threaded.load(std::memory_order_acquire);
    if (needsLock) lock.lock();
    restore.saved.fpcr = state_.fpcr;
    restore.saved.fpsr = state_.fpsr;
    return exited() ? uint64_t(exitCode()) : state_.x[0];
}
int Cpu::start(uint64_t entry, uint64_t stack) {
    {
        std::unique_lock lock(process_.execution, std::defer_lock);
        if (process_.threaded.load(std::memory_order_acquire)) lock.lock();
        setStack(stack);
        state_ = {};
        state_.sp = stack_;
        state_.pc = entry;
        state_.x[30] = returnAddress;
    }
    run();
    return exited() ? exitCode() : int(state_.x[0]);
}
Cpu::Block &Cpu::translate(uint64_t address) {
    auto &blocks = process_.blocks;
    if (address & 3)
        throw Error("arm64_instruction_address", "unaligned ARM64 PC " + hex(address), "program");
    auto code = region(address, 4, Read | Execute, true);
    Block block;
    for (auto pc = address; code.end - pc >= 4 && block.operations.size() < 64; pc += 4) {
        uint32_t word;
        std::memcpy(&word, reinterpret_cast<const void *>(pc), sizeof(word));
        auto operation = decode(word);
        block.operations.push_back(operation);
        if (operation.opcode == Opcode::Atomic || operation.opcode == Opcode::Supervisor ||
            operation.opcode == Opcode::SystemRegister || operation.opcode == Opcode::Unknown)
            block.canInterpretShared = false;
        block.end = pc + 4;
        if (operation.terminates)
            break;
    }
    if (metrics_) ++decoded_;
    auto &result = blocks.emplace(address, std::move(block)).first->second;
    process_.decodedStart = std::min(process_.decodedStart, address);
    process_.decodedEnd = std::max(process_.decodedEnd, result.end);
    return result;
}
Cpu::Block *Cpu::cachedBlock(uint64_t address) {
    auto &entry = recentBlockSlot(address);
    if (entry.block && entry.address == address)
        return entry.block;
    const auto found = process_.blocks.find(address);
    if (found == process_.blocks.end()) return nullptr;
    entry = {address, &found->second};
    return entry.block;
}
Cpu::Block &Cpu::findBlock(uint64_t address) {
    if (auto *block = cachedBlock(address)) return *block;
    auto &block = translate(address);
    recentBlockSlot(address) = {address, &block};
    return block;
}
void Cpu::run() {
    dataRanges_.threadPointer = threadPointer();
    if (std::getenv("MINE_TRACE_STALL") && !process_.watchdogEnabled) {
        process_.watchdogEnabled = true;
        std::thread([process = &process_] {
            uint64_t last = process->progress.load(std::memory_order_relaxed);
            unsigned idle = 0;
            for (;;) {
                std::this_thread::sleep_for(std::chrono::seconds(3));
                const uint64_t now = process->progress.load(std::memory_order_relaxed);
                if (now != last) { last = now; idle = 0; continue; }
                if (++idle < 2) continue;
                std::fprintf(stderr, "mine: stall progress=%llu\n", (unsigned long long)now);
                if (process->execution.try_lock()) {
                    for (auto *cpu : process->processors) {
                        std::fprintf(stderr, "mine: stall thread=%p pc=%llx lr=%llx controller=%d hostcall=%s\n",
                                     (void *)cpu, (unsigned long long)cpu->state_.pc,
                                     (unsigned long long)cpu->state_.x[30],
                                     int(cpu->owner_ != nullptr),
                                     cpu->activeHostCall_ ? cpu->activeHostCall_ : "-");
                        // Guest frame-pointer walk. The thread is parked in a
                        // host call, so the caller chain still uses x29 frames.
                        uint64_t fp = cpu->state_.x[29];
                        for (unsigned depth = 0; depth < 10 && fp; ++depth) {
                            Region r{};
                            if (!translated_vm_region(fp, r.start, r.end, r.access) || r.end - fp < 16)
                                break;
                            const auto *words = reinterpret_cast<const uint64_t *>(fp);
                            const uint64_t next = words[0], lr = words[1];
                            if (!lr) break;
                            std::fprintf(stderr, "mine: stall frame=%u lr=%llx\n",
                                         depth, (unsigned long long)lr);
                            if (next <= fp) break;
                            fp = next;
                        }
                    }
                    process->execution.unlock();
                } else {
                    std::fprintf(stderr, "mine: stall execution lock is held\n");
                }
            }
        }).detach();
    }
    struct Scope {
        Cpu *previous;
        ~Scope() { running_ = previous; }
    } scope{std::exchange(running_, this)};
    auto running = [&] {
        return !exited() && !threadExited_ && state_.pc != returnAddress &&
               (owner_ || !process_.stopping.load(std::memory_order_acquire));
    };
    // Constructors reached through a host adapter inherit that entry's lock.
    // Before pthread_create the sole processor avoids locks altogether.
    while (running() && (scope.previous || !process_.threaded.load(std::memory_order_acquire)))
        runBlock(!scope.previous);
    if (process_.threaded.load(std::memory_order_relaxed))
        while (running())
            executeParallelBlock();
}
void Cpu::executeParallelBlock() {
    if (!process_.exclusiveWaiters.load(std::memory_order_acquire)) {
        std::shared_lock lock(process_.execution);
        if (metrics_) ++sharedLeases_;
        // Keep a bounded run of hot blocks under the same read lock. Mapping
        // changes, cold translations and new exclusive reservations all need
        // the write lock. Recheck signals, writer demand and process exit at
        // each boundary.
        constexpr unsigned maxSharedBlocks = 32;
        struct SharedScope {
            bool &flag;
            SharedScope(bool &f) : flag(f) { flag = true; }
            ~SharedScope() { flag = false; }
        } sharedScope{inSharedLease_};
        for (unsigned i = 0; i < maxSharedBlocks; ++i) {
            if (exited() || state_.pc == returnAddress ||
                (!owner_ && process_.stopping.load(std::memory_order_acquire))) return;
            if (pendingSignals_.load(std::memory_order_relaxed) || asyncCancellationPending()) break;
            if (process_.exclusiveWaiters.load(std::memory_order_relaxed)) return;
            if (state_.pc >= hostCallBase && runSharedHostCall()) {
                if (i + 1 == maxSharedBlocks) return;
                continue;
            }
            const auto *block = cachedBlock(state_.pc);
            if (!block) { if (metrics_) ++breakCold_; break; }
            if (block->native.requiresExclusive()) { if (metrics_) ++breakExclusive_; break; }
            if (canRunNative(*block)) {
                runNative(*block);
            } else if (block->hits == jitThreshold && block->canInterpretShared) {
                // The JIT has already tried this block. Its decoded operations
                // only use thread-local state and checked guest memory.
                interpretBlock(*block);
            } else {
                if (metrics_) ++breakInterpreter_;
                break;
            }
            if (i + 1 == maxSharedBlocks) return;
        }
    }
    struct WriterTicket {
        std::atomic<uint32_t> &counter;
        bool active = true;
        WriterTicket(std::atomic<uint32_t> &c) : counter(c) {
            counter.fetch_add(1, std::memory_order_release);
        }
        void release() {
            if (active) {
                counter.fetch_sub(1, std::memory_order_release);
                active = false;
            }
        }
        ~WriterTicket() { release(); }
    } ticket(process_.exclusiveWaiters);
    std::lock_guard lock(process_.execution);
    ticket.release();
    if (metrics_) ++exclusiveLeases_;
    if (exited() || (!owner_ && process_.stopping.load(std::memory_order_acquire))) return;
    runBlock();
}
bool Cpu::runSharedHostCall() {
    // The caller's shared execution lock pins mappings. Shared host calls that
    // write guest memory still refuse to run while any reservation is live;
    // those keep the checked-store invalidation of the exclusive path.
    if ((state_.pc & 3) || process_.reservations.load(std::memory_order_acquire)) return false;
    const auto index = (state_.pc - hostCallBase) / 4;
    if (index >= process_.calls.size()) return false;
    const auto &call = process_.calls[index];
    if (memoryTransfer(call.access)) {
        if (state_.x[2] > boundedHostCallBytes) return false;
        activeHostCall_ = call.name.c_str();
        call.function(*this, state_);
        activeHostCall_ = nullptr;
    } else if (call.access == HostCallAccess::Shared) {
        call.function(*this, state_);
    } else if (call.access == HostCallAccess::TryShared || call.access == HostCallAccess::Mutex) {
        sharedLease_ = true;
        activeHostCall_ = call.name.c_str();
        // The retry sentinel is written through x0, which is also the first
        // argument (the operation) of a typed host call. Restore it before
        // returning to the exclusive dispatcher, otherwise the retried call
        // sees the sentinel as its operation and fails with a bogus error.
        const uint64_t argument0 = state_.x[0];
        call.function(*this, state_);
        activeHostCall_ = nullptr;
        sharedLease_ = false;
        if (state_.x[0] == trySharedRetry) {
            state_.x[0] = argument0;
            return false;
        }
    } else if (call.access == HostCallAccess::StringLength) {
        const auto address = state_.x[0];
        const auto *text = static_cast<const char *>(readable(address, 1));
        const size_t size = std::min<size_t>(dataRanges_.read.front().end - address, boundedHostCallBytes);
        const auto *end = static_cast<const char *>(std::memchr(text, 0, size));
        if (!end) return false;
        state_.x[0] = size_t(end - text);
    } else {
        return false;
    }
    // A bounded memory call consumes one of the same sixteen lease units as
    // a compiled block. Long ranges/strings and all reentrant bridges still
    // return to the normal exclusive dispatcher; no lease is lengthened.
    if (metrics_) ++sharedHostCalls_;
    state_.hostCallSite = 0;
    state_.pc = state_.x[30];
    return true;
}
void Cpu::publishHostCallEdges() {
    static const bool noEdges = std::getenv("MINE_ARM64_NO_EDGES") != nullptr;
    if (noEdges) return;
    for (size_t i = 0; i < process_.calls.size(); ++i) {
        auto &call = process_.calls[i];
        if (call.access == HostCallAccess::Exclusive) continue;
        if (!call.trampoline) {
            call.trampoline = NativeBlock::compileHostCallTrampoline(
                process_.code, uint32_t(i), &Cpu::fastSharedHostCall, &process_.edges);
        }
        if (call.trampoline) {
            const uint64_t token = hostCallBase + i * 4;
            process_.code.publishLink(token, call.trampoline);
            auto &entry = process_.edges.entries[EdgeTable::slot(token)];
            entry.code.store(call.trampoline, std::memory_order_relaxed);
            entry.pc.store(token, std::memory_order_release);
        }
    }
}
bool Cpu::tryBoundedMemoryHostCall(State &state, HostCallAccess access) const noexcept {
    // Native thunks have no exception unwind record. Consult only cached
    // ranges, which the execution lease pins. On a miss the normal dispatcher
    // can look up a mapping, populate the cache or report a guest fault.
    const auto first = state.x[0];
    if (access == HostCallAccess::StringLength) {
        const size_t limit = std::min<uint64_t>(cachedRangeRemaining(dataRanges_.read, first), boundedHostCallBytes);
        if (!limit) return false;
        const auto *text = reinterpret_cast<const char *>(first);
        const auto *end = static_cast<const char *>(std::memchr(text, 0, limit));
        if (!end) return false;
        state.x[0] = end - text;
        return true;
    }

    const size_t size = state.x[2];
    if (size > boundedHostCallBytes) return false;
    if (!size) {
        if (access == HostCallAccess::MemoryCompare) state.x[0] = 0;
        return true;
    }
    const auto second = state.x[1];
    const auto &firstRanges = access == HostCallAccess::MemoryCompare ? dataRanges_.read : dataRanges_.write;
    if (cachedRangeRemaining(firstRanges, first) < size ||
        (access != HostCallAccess::MemorySet && cachedRangeRemaining(dataRanges_.read, second) < size))
        return false;

    auto *left = reinterpret_cast<void *>(first);
    const auto *right = reinterpret_cast<const void *>(second);
    switch (access) {
    case HostCallAccess::MemoryCopy:
        std::memcpy(left, right, size);
        break;
    case HostCallAccess::MemoryMove:
        std::memmove(left, right, size);
        break;
    case HostCallAccess::MemorySet:
        std::memset(left, int(second), size);
        break;
    case HostCallAccess::MemoryCompare:
        state.x[0] = uint32_t(std::memcmp(left, right, size));
        break;
    default:
        return false;
    }
    return true;
}
bool Cpu::fastSharedHostCall(State *state, uint32_t index) {
    Cpu *cpu = running_;
    if (!cpu || cpu->process_.reservations.load(std::memory_order_acquire) ||
        cpu->process_.exclusiveWaiters.load(std::memory_order_relaxed) ||
        cpu->pendingSignals_.load(std::memory_order_relaxed) ||
        cpu->asyncCancellationPending())
        return false;
    if (index >= cpu->process_.calls.size()) return false;
    const auto &call = cpu->process_.calls[index];
    if (call.access == HostCallAccess::Mutex) {
        const int operation = int(state->x[0]);
        const uint64_t address = state->x[1];
        // Only lock, trylock and unlock can stay on the native stack. A
        // cache miss must reach the dispatcher before writable() can throw.
        if (operation < 2 || operation > 4 ||
            (address && cachedRangeRemaining(cpu->dataRanges_.write, address) < sizeof(uint64_t)))
            return false;
        auto *mutex = reinterpret_cast<void *>(address);
        const int result = operation == 4 ? host_mutex(4, mutex, int(state->x[2])) : host_mutex_trylock(mutex);
        if (operation == 2 && result == darwin_errno(EBUSY)) return false;
        state->x[0] = result;
    } else if (call.access == HostCallAccess::Shared) {
        call.function(*cpu, *state);
    } else if (call.access == HostCallAccess::TryShared) {
        const bool wasShared = cpu->sharedLease_;
        cpu->sharedLease_ = cpu->inSharedLease_;
        const uint64_t arg0 = state->x[0];
        call.function(*cpu, *state);
        cpu->sharedLease_ = wasShared;
        if (state->x[0] == trySharedRetry) {
            state->x[0] = arg0;
            return false;
        }
    } else if (memoryTransfer(call.access) || call.access == HostCallAccess::StringLength) {
        if (!cpu->tryBoundedMemoryHostCall(*state, call.access)) return false;
    } else {
        return false;
    }
    if (cpu->metrics_) ++cpu->sharedHostCalls_;
    const uint64_t ret = state->x[30];
    state->hostCallSite = 0;
    state->pc = ret;
    return true;
}
void Cpu::publishEdge(uint64_t pc, const NativeBlock &native) {
    // Call only with exclusive execution access (or before threading). The
    // generated reader checks pc before loading code, so replacing a colliding
    // slot must never race with a shared-lease native chain.
    if (!native || native.requiresExclusive()) return;
    auto &entry = process_.edges.entries[EdgeTable::slot(pc)];
    if (entry.pc.load(std::memory_order_relaxed) == pc &&
        entry.code.load(std::memory_order_relaxed) == native.code()) return;
    entry.code.store(native.code(), std::memory_order_relaxed);
    entry.pc.store(pc, std::memory_order_release);
}
void Cpu::clearEdges() {
    for (auto &entry : process_.edges.entries) entry.pc.store(0, std::memory_order_relaxed);
}
bool Cpu::canRunNative(const Block &block) const {
    // Guarded native stores fall back at the instruction when a reservation
    // is live. The rest of the block can still run on a shared lease.
    return bool(block.native);
}
void Cpu::clearExclusive() {
    if (!exclusive_.size.load(std::memory_order_relaxed)) return;
    if (!exclusive_.size.exchange(0)) return;
    exclusive_.address.store(0, std::memory_order_relaxed);
    if (process_.reservations.fetch_sub(1, std::memory_order_acq_rel) == 1)
        process_.edges.blocked.store(0, std::memory_order_relaxed);
}
void Cpu::beginReservation(uint64_t address, uint64_t value, unsigned size) {
    if (!exclusive_.size.exchange(size, std::memory_order_release)) {
        process_.reservations.fetch_add(1, std::memory_order_relaxed);
        process_.edges.blocked.store(1, std::memory_order_relaxed);
    }
    exclusive_.value = value;
    exclusive_.address.store(address, std::memory_order_relaxed);
}
// Native LDXR and STXR use range-checked addresses under the exclusive lease.
uint64_t Cpu::reservationLoad(void *, uint64_t address, unsigned bytes) {
    Cpu *cpu = running_;
    if (!cpu) return 0;
    const auto load = [address]<class T> {
        return __atomic_load_n(reinterpret_cast<const T *>(address), __ATOMIC_ACQUIRE);
    };
    uint64_t value = 0;
    switch (bytes) {
    case 8: value = load.template operator()<uint64_t>(); break;
    case 4: value = load.template operator()<uint32_t>(); break;
    case 2: value = load.template operator()<uint16_t>(); break;
    default: value = load.template operator()<uint8_t>(); break;
    }
    cpu->beginReservation(address, value, bytes);
    return value;
}
uint64_t Cpu::reservationStore(void *, uint64_t address, uint64_t value, unsigned bytes) {
    Cpu *self = running_;
    if (!self) return 1;
    auto &cpu = *self;
    const uint64_t reservedAddress = cpu.exclusive_.address.load(std::memory_order_relaxed);
    const uint64_t reservedValue = cpu.exclusive_.value;
    const unsigned reservedSize = cpu.exclusive_.size.load(std::memory_order_relaxed);
    cpu.clearExclusive();
    if (reservedAddress != address || reservedSize != bytes) return 1;
    cpu.invalidateReservations(address, bytes);
    const auto store = [=]<class T> {
        T expected = T(reservedValue);
        return __atomic_compare_exchange_n(reinterpret_cast<T *>(address), &expected, T(value),
                                           false, __ATOMIC_RELEASE, __ATOMIC_RELAXED);
    };
    switch (bytes) {
    case 8: return !store.template operator()<uint64_t>();
    case 4: return !store.template operator()<uint32_t>();
    case 2: return !store.template operator()<uint16_t>();
    default: return !store.template operator()<uint8_t>();
    }
}
void Cpu::runNative(const Block &block) {
    const uint64_t start = state_.pc;
    state_.chainBudget = chainBudgetLimit_;
    if (metrics_) ++nativeExecutions_;
    if (!block.native(state_, dataRanges_)) {
        // A memory guard or failed authentication can return here. The block
        // already contains that instruction. The execution lock pins the
        // mapping and prevents a reservation from starting during a native store.
        // After direct edges the faulting instruction can belong to a later
        // block than the one this dispatcher call entered, so resolve it from
        // the recorded block start.
        if (metrics_) ++nativeMemoryMisses_;
        const uint64_t ownerStart = state_.blockStart;
        const Block *owner = ownerStart == start ? &block : cachedBlock(ownerStart);
        if (!owner || state_.pc < ownerStart || (state_.pc - ownerStart) / 4 >= owner->operations.size()) {
            owner = &block;
            execute(block.operations[(state_.pc - start) / 4]);
            return;
        }
        execute(owner->operations[(state_.pc - ownerStart) / 4]);
    }
}
void Cpu::runBlock(bool allowAsyncCancel) {
    if (process_.watchdogEnabled) process_.progress.fetch_add(1, std::memory_order_relaxed);
    // Leave native adapters and nested callbacks before running guest cleanup.
    // The guest stack and its pthread cleanup records remain available.
    if (allowAsyncCancel && asyncCancellationPending()) {
        cancellationEnabled_ = false;
        state_.hostCallSite = 0;
        state_.pc = asyncCancelEntry_;
        state_.x[30] = returnAddress;
    }
    if (pendingSignals_.load(std::memory_order_relaxed)) {
        if (state_.hostCallSite && hasBoundHostCall(state_.pc)) {
            // An adapter can block, so a signal pending at entry belongs to
            // the guest branch before it. Resume there with the original LR
            // if the handler leaves PC alone, including BLR with LR as input.
            const uint64_t target = state_.pc, link = state_.x[30];
            const uint64_t site = std::exchange(state_.hostCallSite, 0);
            state_.pc = site & ~uint64_t(1);
            if (site & 1) state_.x[30] = state_.hostCallIncomingLR;
            if (deliverSignal()) return;
            state_.pc = target;
            state_.x[30] = link;
        } else {
            deliverSignal();
        }
        if (exited() || threadExited_) return;
    }
    if (state_.pc >= hostCallBase && !(state_.pc & 3)) {
        auto index = (state_.pc - hostCallBase) / 4;
        if (index < process_.calls.size()) {
            clearExclusive();
            state_.hostCallSite = 0;
            activeHostCall_ = process_.calls[index].name.c_str();
            if (process_.jscBorrowedBuffer && process_.calls[index].name.starts_with("_mine_host_jsc_"))
                removeRegion(std::exchange(process_.jscBorrowedBuffer, 0));
            process_.calls[index].function(*this, state_);
            if (process_.jscFinalizers && process_.calls[index].name.starts_with("_mine_host_jsc_"))
                drainJscFinalizers();
            activeHostCall_ = nullptr;
            state_.pc = state_.x[30];
            if (auto mask = std::exchange(suspendDeliveryMask_, std::nullopt))
                deliverSignal(&*mask);
            return;
        }
    }
    auto &block = findBlock(state_.pc);
    if (jit_ && block.hits < jitThreshold && ++block.hits == jitThreshold) {
        if (process_.code.full()) {
            for (auto &[address, entry] : process_.blocks)
                if (entry.native) {
                    NativeBlock empty;
                    entry.native.swap(empty);
                    entry.hits = 0;
                }
            block.hits = jitThreshold;
            clearEdges();
            for (auto &call : process_.calls) call.trampoline = nullptr;
            process_.code.reset();
            process_.compiled = 0;
            publishHostCallEdges();
        }
        static const bool noEdges = std::getenv("MINE_ARM64_NO_EDGES") != nullptr;
        auto native = NativeBlock::compile(process_.code, state_.pc, block.operations,
                                           noEdges ? nullptr : &process_.edges, process_.pointerKeys.has_value());
        if (native) {
            if (!noEdges && !native.requiresExclusive())
                process_.code.publishLink(state_.pc, native.code());
            block.native.swap(native);
            ++process_.compiled;
        }
    }
    if (canRunNative(block)) {
        // This dispatcher owns exclusive execution access. Recover a cleared
        // or colliding edge here, never from the shared runNative() path.
        publishEdge(state_.pc, block.native);
        runNative(block);
        return;
    }
    interpretBlock(block);
}
void Cpu::interpretBlock(const Block &block) {
    for (const auto &operation : block.operations) {
        const bool terminates = operation.terminates;
        execute(operation);
        // Calls and branches end the block. SVC can also invalidate the
        // current mapping, so never advance an iterator after it runs.
        if (terminates)
            break;
    }
}
void Cpu::exit(int status, bool finalize) {
    exited_ = true;
    finalize_ = finalize;
    exitCode_ = status & 255;
    if (!owner_ || process_.threaded.load(std::memory_order_relaxed)) {
        if (process_.exitStatus.load(std::memory_order_relaxed) < 0) {
            process_.finalizeRequested.store(finalize, std::memory_order_relaxed);
            process_.exitStatus.store(exitCode_, std::memory_order_release);
        }
        process_.workersChanged.notify_all();
    }
}
[[noreturn]] void Cpu::unsupported(uint32_t word) const {
    throw Error("arm64_instruction", "unsupported ARM64 instruction " + hex(word) + " at " + hex(state_.pc - 4));
}
void Cpu::supervisorCall(uint32_t word) {
    if (((word >> 5) & 0xffff) != 0x80)
        unsupported(word);
    clearExclusive();
    auto &x = state_.x;
    const auto number = x[16] ? x[16] : x[0];
    const unsigned first = x[16] ? 0 : 1;
    uint64_t secondResult = 0;
    int error = 0;
    int64_t result = 0;
    switch (number) {
    case 1:
        exit(int(x[first]));
        return;
    case 3: case 4: case 396: case 397: {
        const bool reading = number == 3 || number == 396;
        try {
            result = transferDescriptor(int(x[first]), x[first + 1], x[first + 2], reading, number == 3 || number == 4);
        } catch (const Error &failure) {
            if (failure.code != "arm64_data_address") throw;
            error = EFAULT;
        }
        break;
    }
    case 6: case 399: result = socket_aware_close(int(x[first])); break;
    case 5: case 398: result = openFile(-2, x[first], int(x[first + 1]), unsigned(x[first + 2])); break;
    case 463: case 464:
        result = openFile(int(x[first]), x[first + 1], int(x[first + 2]), unsigned(x[first + 3]));
        break;
    default:
        if (!darwin_arm64_process_syscall(number, result, secondResult)) error = ENOSYS;
        break;
    }
    if (result < 0)
        error = errno;
    state_.nzcv = (state_.nzcv & ~carry) | (error ? carry : 0);
    x[0] = error ? uint64_t(darwin_errno(error)) : uint64_t(result);
    x[1] = error ? 0 : secondResult;
}
void Cpu::execute(const Operation &operation) {
    if (metrics_) {
        if (operation.opcode == Opcode::VectorSaturatingNarrowShift)
            process_.satNarrowOps.fetch_add(1, std::memory_order_relaxed);
        else if (operation.opcode == Opcode::VectorImmediateShift)
            process_.shiftInsertOps.fetch_add(1, std::memory_order_relaxed);
        else if (operation.opcode == Opcode::VectorIndexedMultiply)
            process_.indexedMulOps.fetch_add(1, std::memory_order_relaxed);
    }
    const uint32_t word = operation.word;
    const uint64_t pc = state_.pc;
    state_.pc += 4;
    const unsigned d = word & 31, n = word >> 5 & 31, m = word >> 16 & 31;
    const unsigned bits = word >> 31 ? 64 : 32;
    const auto get = [&](unsigned index) { return reg(state_, index); };
    const auto put = [&](uint64_t value) { set(state_, d, value, bits); };
    switch (operation.opcode) {
    case Opcode::Address: {
        auto offset = signedField(((word >> 5 & 0x7ffff) << 2) | (word >> 29 & 3), 21);
        auto value = word >> 31 ? (pc & ~uint64_t{4095}) + uint64_t(offset * 4096)
                                : pc + uint64_t(offset);
        set(state_, d, value, 64);
        return;
    }
    case Opcode::AddImmediate: {
        const bool flags = word >> 29 & 1;
        const uint64_t immediate = uint64_t(word >> 10 & 4095) << (word >> 22 & 1 ? 12 : 0);
        set(state_, d, add(state_, reg(state_, n, true), immediate, bits, word >> 30 & 1, flags),
            bits, !flags);
        return;
    }
    case Opcode::MoveWide: {
        unsigned kind = word >> 29 & 3, shift = (word >> 21 & 3) * 16;
        if (kind == 1 || shift >= bits)
            break;
        uint64_t value = uint64_t(word >> 5 & 0xffff) << shift;
        if (kind == 0) value = ~value;
        if (kind == 3) value |= get(d) & ~(uint64_t{0xffff} << shift);
        put(value);
        return;
    }
    case Opcode::LogicalImmediate:
    case Opcode::Bitfield: {
        unsigned high = word >> 22 & 1, s = word >> 10 & 63, r = word >> 16 & 63, op = word >> 29 & 3;
        const bool immediate = operation.opcode == Opcode::LogicalImmediate;
        if (immediate ? (bits == 32 && high) : (high != (bits == 64) || r >= bits || s >= bits || op == 3))
            break;
        auto masks = decodeBitMasks(high, s, r, bits, immediate);
        if (!masks)
            break;
        const uint64_t source = get(n);
        if (immediate) {
            uint64_t value = logical(op, source, masks->write);
            if (op == 3) state_.nzcv = signZero(value, bits);
            put(value);
        } else {
            uint64_t rotated = rotateRight(source, r, bits) & masks->write;
            uint64_t preserved = op == 1 ? get(d) : 0;
            uint64_t sign = op == 0 && (source >> s & 1) ? UINT64_MAX : preserved;
            uint64_t value = (sign & ~masks->test) | ((rotated | (preserved & ~masks->write)) & masks->test);
            put(value);
        }
        return;
    }
    case Opcode::Extract: {
        unsigned amount = word >> 10 & 63;
        if ((word >> 22 & 1) != (bits == 64) || amount >= bits)
            break;
        uint64_t low = get(m) & lowMask(bits);
        put(amount ? (low >> amount) | (get(n) << (bits - amount)) : low);
        return;
    }
    case Opcode::AddRegister: {
        const bool extended = word >> 21 & 1, flags = word >> 29 & 1;
        unsigned kind = word >> 22 & 3, amount = word >> 10 & (extended ? 7 : 63);
        if (extended ? (amount > 4 || kind) : (amount >= bits || kind == 3))
            break;
        auto value = extended ? extend(get(m), word >> 13 & 7) << amount
                              : shifted(get(m), kind, amount, bits);
        set(state_, d, add(state_, reg(state_, n, extended), value, bits, word >> 30 & 1, flags),
            bits, extended && !flags);
        return;
    }
    case Opcode::AddCarry:
        put(addCarry(state_, get(n), get(m), bits, word >> 30 & 1, word >> 29 & 1));
        return;
    case Opcode::LogicalRegister: {
        unsigned op = word >> 29 & 3, amount = word >> 10 & 63;
        if (amount >= bits)
            break;
        uint64_t other = shifted(get(m), word >> 22 & 3, amount, bits);
        if (word >> 21 & 1)
            other = ~other;
        uint64_t value = logical(op, get(n), other);
        if (op == 3) state_.nzcv = signZero(value, bits);
        put(value);
        return;
    }
    case Opcode::ConditionalSelect: {
        uint64_t value = get(n);
        if (!conditionHolds(state_.nzcv, word >> 12 & 15)) {
            value = get(m);
            if (word >> 30 & 1) value = ~value;
            if (word >> 10 & 1) ++value;
        }
        put(value);
        return;
    }
    case Opcode::ConditionalCompare:
        if (conditionHolds(state_.nzcv, word >> 12 & 15))
            add(state_, get(n), word >> 11 & 1 ? m : get(m), bits, word >> 30 & 1, true);
        else
            state_.nzcv = (word & 15) << 28;
        return;
    case Opcode::Multiply: {
        const unsigned mode = word >> 21 & 7;
        const uint64_t left = get(n), right = get(m);
        uint64_t product;
        if (mode == 0) product = left * right;
        else if (mode == 1)
            product = uint64_t(signedField(left, 32) * signedField(right, 32));
        else if (mode == 5)
            product = uint64_t(uint32_t(left)) * uint32_t(right);
        else {
            if (mode == 2)
                put(uint64_t((__int128(std::bit_cast<int64_t>(left)) * std::bit_cast<int64_t>(right)) >> 64));
            else
                put(uint64_t((__uint128_t(left) * right) >> 64));
            return;
        }
        uint64_t accum = get(word >> 10 & 31);
        put(word >> 15 & 1 ? accum - product : accum + product);
        return;
    }
    case Opcode::CRC: {
        static constexpr auto ieee = crcTable(0xedb88320);
        static constexpr auto castagnoli = crcTable(0x82f63b78);
        const auto &table = (word & (1u << 12)) ? castagnoli : ieee;
        auto crc = uint32_t(get(n));
        uint64_t data = get(m);
        for (unsigned i = 0; i < (1u << (word >> 10 & 3)); ++i, data >>= 8)
            crc = (crc >> 8) ^ table[uint8_t(crc ^ data)];
        set(state_, d, crc, 32);
        return;
    }
    case Opcode::DivideShift: {
        uint64_t left = get(n) & lowMask(bits), right = get(m) & lowMask(bits);
        unsigned mode = word >> 10 & 63;
        if (mode == 2) put(right ? left / right : 0);
        else if (mode == 3) put(signedDivide(left, right, bits));
        else if (mode >= 8 && mode <= 11) put(shifted(left, mode - 8, right & (bits - 1), bits));
        else break;
        return;
    }
    case Opcode::IntegerUnary: {
        uint64_t value = get(n) & lowMask(bits);
        unsigned op = word >> 10 & 63;
        if (op == 0) {
            uint64_t reversed = 0;
            for (unsigned bit = 0; bit < bits; ++bit)
                reversed = (reversed << 1) | (value >> bit & 1);
            put(reversed);
        } else if (op == 1)
            put(((value & 0x00ff00ff00ff00ffull) << 8) | ((value >> 8) & 0x00ff00ff00ff00ffull));
        else if (op == 2)
            put(bits == 64 ? (uint64_t(__builtin_bswap32(uint32_t(value >> 32))) << 32) |
                               __builtin_bswap32(uint32_t(value)) : __builtin_bswap32(uint32_t(value)));
        else if (op == 3 && bits == 64)
            put(__builtin_bswap64(value));
        else if (op == 4)
            put(std::countl_zero(value) - (64 - bits));
        else if (op == 5) {
            if (value >> (bits - 1)) value = ~value & lowMask(bits);
            put(std::countl_zero(value) - (65 - bits));
        } else break;
        return;
    }
    case Opcode::Floating:
        if (word >> 22 & 1) floating<double>(state_, word);
        else floating<float>(state_, word);
        return;
    case Opcode::FloatingAbsDifference: {
        std::array<uint64_t, 2> result{};
        const bool scalar = word >> 28 & 1, doubles = word >> 22 & 1;
        const unsigned lanes = scalar ? 1 : (word >> 30 & 1 ? 16 : 8) / (doubles ? 8 : 4);
        if (doubles) {
            for (unsigned i = 0; i < lanes; ++i)
                result[i] = std::bit_cast<uint64_t>(std::abs(std::bit_cast<double>(state_.v[n][i]) -
                                                             std::bit_cast<double>(state_.v[m][i])));
        } else {
            auto a = std::bit_cast<std::array<float, 4>>(state_.v[n]);
            auto b = std::bit_cast<std::array<float, 4>>(state_.v[m]);
            std::array<float, 4> out{};
            for (unsigned i = 0; i < lanes; ++i) out[i] = std::abs(a[i] - b[i]);
            result = std::bit_cast<decltype(result)>(out);
        }
        state_.v[d] = result;
        return;
    }
    case Opcode::FloatingConditionalCompare: {
        // FCCMP/FCCMPE: when the condition holds, compare Rn and Rm and set
        // NZCV exactly as FCMP; otherwise copy the immediate NZCV in bits 3:0.
        // FCCMPE additionally raises the invalid exception on a signalling NaN.
        const bool f64 = word >> 22 & 1;
        const unsigned n = word >> 5 & 31, m = word >> 16 & 31;
        // FCCMP d0, d1, #imm, cond: bits 11:10 are 01, bit 4 selects the
        // signalling (FCCMPE) form, bits 15:12 hold both the condition and the
        // immediate NZCV to install when the condition fails.
        const bool signal = word & (1u << 4);
        // imm4 carries N,Z,C,V in bits 3:0; the state keeps them in the
        // architectural 31:28 positions, so expand rather than copy.
        const uint32_t immediate = word & 15;
        if (!conditionHolds(state_.nzcv, word >> 12 & 15)) {
            // The immediate replaces all four flags, so clear first: reading a
            // stale Z from the preceding CMP is the classic FCCMP mistake.
            state_.nzcv = 0;
            state_.nzcv = (immediate & 8 ? negative : 0) | (immediate & 4 ? zero : 0) |
                          (immediate & 2 ? carry : 0) | (immediate & 1 ? overflow : 0);
            return;
        }
        if (f64) {
            const auto a = std::bit_cast<double>(state_.v[n][0]);
            const auto b = std::bit_cast<double>(state_.v[m][0]);
            if (signal && (std::isnan(a) || std::isnan(b))) state_.fpsr |= 1;
            state_.nzcv = std::isunordered(a, b) ? carry | overflow
                          : a < b              ? negative
                          : a == b             ? zero | carry
                                               : carry;
        } else {
            const auto a = std::bit_cast<float>(uint32_t(state_.v[n][0]));
            const auto b = std::bit_cast<float>(uint32_t(state_.v[m][0]));
            if (signal && (std::isnan(a) || std::isnan(b))) state_.fpsr |= 1;
            state_.nzcv = std::isunordered(a, b) ? carry | overflow
                          : a < b              ? negative
                          : a == b             ? zero | carry
                                               : carry;
        }
        return;
    }
    case Opcode::FloatingFused:
        if (word >> 22 & 1) floatingFused<double>(state_, word);
        else floatingFused<float>(state_, word);
        return;
    case Opcode::FloatingImmediate: {
        const bool f64 = word >> 22 & 1;
        state_.v[d] = {expandFloatImmediate(uint8_t(word >> 13), f64), 0};
        return;
    }
    case Opcode::FloatingUnary: {
        const bool f64 = word >> 22 & 1;
        const auto value = state_.v[n][0] & lowMask(f64 ? 64 : 32);
        const auto sign = uint64_t{1} << (f64 ? 63 : 31);
        const unsigned operation = word >> 15 & 63;
        if ((operation > 5 && (operation < 8 || operation > 15 || operation == 13)) ||
            (operation == 4 && !f64) || (operation == 5 && f64))
            break;
        uint64_t result = value;
        switch (operation) {
        case 0: result = value; break; // FMOV
        case 1: result = value & ~sign; break; // FABS
        case 2: result = value ^ sign; break; // FNEG
        case 3: // FSQRT
            result = f64 ? std::bit_cast<uint64_t>(std::sqrt(std::bit_cast<double>(value)))
                         : std::bit_cast<uint32_t>(std::sqrt(std::bit_cast<float>(uint32_t(value))));
            break;
        case 4: // FCVT S, D
            result = std::bit_cast<uint32_t>(float(std::bit_cast<double>(value)));
            break;
        case 5: // FCVT D, S
            result = std::bit_cast<uint64_t>(double(std::bit_cast<float>(uint32_t(value))));
            break;
        default: { // FRINT{N,P,M,Z,A,X,I}
            unsigned mode = operation < 14 ? operation - 8 : state_.fpcr >> 22 & 3;
            double input = f64 ? std::bit_cast<double>(value) : std::bit_cast<float>(uint32_t(value));
            double rounded = roundFloating(input, mode);
            if (operation == 14 && !std::isnan(input) && rounded != input) state_.fpsr |= 16;
            result = f64 ? std::bit_cast<uint64_t>(rounded) : std::bit_cast<uint32_t>(float(rounded));
            break;
        }
        }
        state_.v[d] = {result, 0};
        return;
    }
    case Opcode::FloatingScalarConvert: {
        const bool isUnsigned = word >> 29 & 1;
        const uint64_t value = state_.v[n][0];
        const bool fixed = word >> 24 & 1;
        const unsigned immediate = word >> 16 & 127;
        if (fixed && immediate < 32) break; // Only scalar D is encodable.
        const bool f64 = fixed || (word >> 22 & 1);
        const int fraction = fixed ? 128 - int(immediate) : 0;
        if (fraction > 64) break;
        if (fixed ? !(word & 4096) : (word & 0x0000fc00) == 0xd800) {
            if (f64) integerToFloating<double>(state_, d, value, 64, !isUnsigned, fraction);
            else integerToFloating<float>(state_, d, value, 32, !isUnsigned);
        } else {
            unsigned operation = word >> 12 & 15;
            unsigned mode = fixed ? 3 : operation == 12 ? 4 : ((operation - 10) * 2 + (word >> 23 & 1));
            // Non-fixed encodings order their modes as nearest, plus infinity,
            // minus infinity and zero.
            double real = f64 ? std::bit_cast<double>(value) : std::bit_cast<float>(uint32_t(value));
            uint64_t result = floatingToInteger(state_, real, f64 ? 64 : 32, !isUnsigned, mode, fraction);
            state_.v[d] = {result & lowMask(f64 ? 64 : 32), 0};
        }
        return;
    }
    case Opcode::FloatingFixedConvert:
    case Opcode::FloatingConvert: {
        const bool f64 = word >> 22 & 1;
        const unsigned kind = word >> 16 & 31;
        int fractionalBits = 0;
        if (operation.opcode == Opcode::FloatingFixedConvert) {
            if (kind != 2 && kind != 3 && kind != 24 && kind != 25) break;
            fractionalBits = 64 - int(word >> 10 & 63);
            if (unsigned(fractionalBits) > bits) break;
        } else if (kind == 24) {
            put(truncateFloatToSignedInteger(&state_, word));
            return;
        }
        switch (kind) {
        case 2: case 3: {
            if (f64) integerToFloating<double>(state_, d, get(n), bits, kind == 2, fractionalBits);
            else integerToFloating<float>(state_, d, get(n), bits, kind == 2, fractionalBits);
            return;
        }
        case 0: case 1: case 4: case 5: case 8: case 9: case 16: case 17: case 24: case 25: {
            unsigned mode = kind == 4 || kind == 5 ? 4 : kind >> 3;
            double value = f64 ? std::bit_cast<double>(state_.v[n][0])
                               : std::bit_cast<float>(uint32_t(state_.v[n][0]));
            put(floatingToInteger(state_, value, bits, !(kind & 1), mode, fractionalBits));
            return;
        }
        case 6: case 7:
            if (f64 != (bits == 64)) break;
            if (word >> 16 & 1) state_.v[d] = {get(n) & lowMask(bits), 0};
            else put(state_.v[n][0]);
            return;
        }
        break;
    }
    case Opcode::Branch:
        if (word >> 31) state_.x[30] = state_.pc;
        state_.pc = pc + uint64_t(signedField(word, 26) * 4);
        return;
    case Opcode::BranchRegister: {
        uint64_t destination = get(n);
        if (!plainRegisterBranch(word)) {
            if (!authenticatedRegisterBranch(word)) break;
            const auto target = authenticatedTarget(state_, word);
            if (!target)
                throw Error("arm64_pointer_auth", "ARM64 branch authentication failed at " + hex(pc), "program");
            destination = *target;
        }
        const bool link = word & (1u << 21);
        if (destination >= hostCallBase) {
            state_.hostCallSite = pc | uint64_t(link);
            if (link) state_.hostCallIncomingLR = state_.x[30];
        }
        if (link) state_.x[30] = state_.pc;
        state_.pc = destination;
        return;
    }
    case Opcode::ConditionalBranch:
        if (conditionHolds(state_.nzcv, word & 15))
            state_.pc = pc + uint64_t(signedField(word >> 5, 19) * 4);
        return;
    case Opcode::CompareBranch:
        if (((get(d) & lowMask(bits)) != 0) == bool(word >> 24 & 1))
            state_.pc = pc + uint64_t(signedField(word >> 5, 19) * 4);
        return;
    case Opcode::TestBranch: {
        unsigned bit = ((word >> 31) << 5) | (word >> 19 & 31);
        if (bool(get(d) >> bit & 1) == bool(word >> 24 & 1))
            state_.pc = pc + uint64_t(signedField(word >> 5, 14) * 4);
        return;
    }
    case Opcode::Supervisor:
        supervisorCall(word);
        return;
    case Opcode::LoadLiteral: {
        unsigned op = word >> 30, bytes = 4u << (op & 1);
        uint64_t address = pc + uint64_t(signedField(word >> 5, 19) * 4);
        if (word >> 26 & 1) {
            if (op == 3) break;
            state_.v[d] = {};
            read(address, state_.v[d].data(), op == 2 ? 16 : bytes);
        } else if (op < 3) {
            uint64_t value = load(address, op == 2 ? 4 : bytes);
            set(state_, d, op == 2 ? uint64_t(signedField(value, 32)) : value, op ? 64 : 32);
        }
        return;
    }
    case Opcode::LoadAuth: {
        const bool writeback = word & (1u << 11);
        if (writeback && n != 31 && n == d) break;
        const auto base = authenticatePointer(2 + (word >> 23 & 1), reg(state_, n, true), 0);
        if (!base)
            throw Error("arm64_pointer_auth", "ARM64 load authentication failed at " + hex(pc), "program");
        if (n == 31 && (*base & 15))
            throw Error("arm64_data_address", "unaligned ARM64 stack pointer at " + hex(pc), "program");
        const uint64_t address = *base + uint64_t(authenticatedLoadOffset(word));
        set(state_, d, load(address, 8), 64);
        if (writeback) set(state_, n, address, 64, true);
        return;
    }
    case Opcode::LoadStore: {
        const bool vector = word >> 26 & 1, scaled = word >> 24 & 1;
        unsigned size = word >> 30, mode = word >> 10 & 3, op = word >> 22 & 3;
        unsigned shift = vector && (op & 2) ? 4 : size;
        if (vector && (op & 2) && size)
            break;
        unsigned bytes = 1u << shift;
        uint64_t address = reg(state_, n, true), delta;
        const bool offsetReg = !scaled && (word >> 21 & 1);
        if (scaled)
            delta = uint64_t(word >> 10 & 4095) << shift;
        else if (offsetReg) {
            unsigned option = word >> 13 & 7;
            if (mode != 2 || !(option & 2))
                break;
            delta = extend(get(m), option) << (word >> 12 & 1 ? shift : 0);
        } else
            delta = uint64_t(signedField(word >> 12, 9));
        const bool post = !scaled && !offsetReg && mode == 1;
        const bool writeback = !scaled && !offsetReg && (mode == 1 || mode == 3);
        auto target = address + (post ? 0 : delta);
        if (vector) {
            if (op & 1) {
                state_.v[d] = {};
                read(target, state_.v[d].data(), bytes);
            } else write(target, state_.v[d].data(), bytes);
        } else if (!op)
            store(target, bytes, get(d));
        else if (op == 1)
            set(state_, d, load(target, bytes), size == 3 ? 64 : 32);
        else if (size < 3 && (op == 2 || size < 2))
            set(state_, d, uint64_t(signedField(load(target, bytes), 8 * bytes)), op == 2 ? 64 : 32);
        else if (size != 3 || op != 2)
            break;
        if (writeback)
            set(state_, n, address + delta, 64, true);
        return;
    }
    case Opcode::LoadPair: {
        const bool vector = word >> 26 & 1, reading = word >> 22 & 1;
        unsigned op = word >> 30, mode = word >> 23 & 3, second = word >> 10 & 31;
        if (op == 3 || (!vector && op == 1 && !reading))
            break;
        unsigned bytes = vector ? 4u << op : op == 2 ? 8 : 4;
        uint64_t base = reg(state_, n, true), delta = uint64_t(signedField(word >> 15, 7) * bytes);
        uint64_t target = base + (mode == 1 ? 0 : delta);
        if (vector) {
            if (reading) {
                state_.v[d] = {};
                state_.v[second] = {};
                read(target, state_.v[d].data(), bytes);
                read(target + bytes, state_.v[second].data(), bytes);
            } else {
                write(target, state_.v[d].data(), bytes);
                write(target + bytes, state_.v[second].data(), bytes);
            }
        } else if (reading) {
            uint64_t first = load(target, bytes), next = load(target + bytes, bytes);
            set(state_, d, op == 1 ? uint64_t(signedField(first, 32)) : first, op ? 64 : 32);
            set(state_, second, op == 1 ? uint64_t(signedField(next, 32)) : next, op ? 64 : 32);
        } else {
            store(target, bytes, get(d));
            store(target + bytes, bytes, get(second));
        }
        if (mode & 1)
            set(state_, n, base + delta, 64, true);
        return;
    }
    case Opcode::Atomic: {
        unsigned size = word >> 30, bytes = 1u << size;
        uint64_t target = reg(state_, n, true);
        if ((word & pairCompareMask) == pairCompareValue) {
            if ((m | d) & 1) break;
            const bool wide = word >> 30 & 1;
            const unsigned length = wide ? 16 : 8;
            if (target & (length - 1))
                throw Error("arm64_data_address", "unaligned ARM64 pair compare-and-swap at " + hex(target), "program");
            readable(target, length);
            auto *address = writable(target, length);
            uint64_t low = get(m), high = get(m + 1);
            if (wide) {
                comparePair(address, low, high, get(d), get(d + 1));
            } else {
                uint64_t pair = uint32_t(low) | (uint64_t(uint32_t(high)) << 32);
                const uint64_t replacement = uint32_t(get(d)) | (uint64_t(uint32_t(get(d + 1))) << 32);
                __atomic_compare_exchange_n(static_cast<uint64_t *>(address), &pair, replacement,
                                            false, __ATOMIC_SEQ_CST, __ATOMIC_SEQ_CST);
                low = uint32_t(pair);
                high = pair >> 32;
            }
            set(state_, m, low, wide ? 64 : 32);
            set(state_, m + 1, high, wide ? 64 : 32);
            return;
        }
        if ((word & 0x3f200c00) == 0x19000000) {
            unsigned mode = word >> 22 & 3;
            if ((mode >= 2 && size == 3) || (mode == 3 && size == 2))
                break;
            target += uint64_t(signedField(word >> 12, 9));
            // RCpc immediate accesses use ordinary load/store alignment.
            // x86 memory ordering already supplies their acquire/release.
            if (!mode) {
                std::atomic_signal_fence(std::memory_order_release);
                store(target, bytes, get(d));
            } else {
                uint64_t value = load(target, bytes);
                std::atomic_signal_fence(std::memory_order_acquire);
                if (mode >= 2)
                    value = uint64_t(signedField(value, 8 * bytes));
                set(state_, d, value, mode == 2 || size == 3 ? 64 : 32);
            }
            return;
        }
        if (target & (bytes - 1))
            throw Error("arm64_data_address", "unaligned ARM64 atomic access at " + hex(target), "program");
        const bool exclusive = (word & 0x3fa07c00) == 0x08007c00;
        const bool rcpc = (word & 0x3ffffc00) == 0x38bfc000;
        const bool ordered = rcpc || (word & 0x3fbffc00) == 0x089ffc00;
        const bool cas = (word & 0x3fa07c00) == 0x08a07c00;
        unsigned op = word >> 12 & 15;
        if (exclusive ? ((word & (1u << 22)) && m != 31) : (!ordered && !cas && op > 8))
            break;
        auto operate = [&]<class T>() {
            if (exclusive) {
                const bool orderedExclusive = word & (1u << 15);
                if (word & (1u << 22)) {
                    T value = __atomic_load_n(static_cast<const T *>(readable(target, bytes)),
                                              orderedExclusive ? __ATOMIC_ACQUIRE : __ATOMIC_RELAXED);
                    beginReservation(target, uint64_t(value), bytes);
                    set(state_, d, value, size == 3 ? 64 : 32);
                } else {
                    const uint64_t reservedAddress = exclusive_.address.load(std::memory_order_relaxed);
                    const uint64_t reservedValue = exclusive_.value;
                    const unsigned reservedSize = exclusive_.size.load(std::memory_order_relaxed);
                    clearExclusive();
                    bool stored = false;
                    if (reservedAddress == target && reservedSize == bytes) {
                        T expected = T(reservedValue);
                        stored = __atomic_compare_exchange_n(static_cast<T *>(writable(target, bytes)),
                                                            &expected, T(get(d)), false,
                                                            orderedExclusive ? __ATOMIC_RELEASE : __ATOMIC_RELAXED,
                                                            __ATOMIC_RELAXED);
                    } else {
                        // A fused LDXR records no reservation, so a guard-bailed
                        // fused STXR retries through this mismatch branch. Prime
                        // this CPU's write range anyway or the native block bails
                        // on every retry and the guest loop never re-warms it.
                        // Region faults stay silent to match hardware: an
                        // unmatched exclusive store simply fails.
                        try {
                            checkDataRange(dataRanges_.write, target, bytes, Write);
                        } catch (const Error &) {
                        }
                    }
                    set(state_, m, !stored, 32);
                }
                return;
            }
            if (ordered) {
                if (rcpc || (word & (1u << 22)))
                    put(__atomic_load_n(static_cast<const T *>(readable(target, bytes)), __ATOMIC_ACQUIRE));
                else
                    __atomic_store_n(static_cast<T *>(writable(target, bytes)), T(get(d)), __ATOMIC_RELEASE);
                return;
            }
            readable(target, bytes);
            auto *address = static_cast<T *>(writable(target, bytes));
            const bool acquire = cas ? word & (1u << 22) : d != 31 && (word & (1u << 23));
            const bool release = word & (1u << (cas ? 15 : 22));
            int order = acquire ? (release ? __ATOMIC_ACQ_REL : __ATOMIC_ACQUIRE)
                                : (release ? __ATOMIC_RELEASE : __ATOMIC_RELAXED);
            if (cas) {
                T expected = T(get(m));
                __atomic_compare_exchange_n(address, &expected, T(get(d)), false, order,
                                            acquire ? __ATOMIC_ACQUIRE : __ATOMIC_RELAXED);
                set(state_, m, expected, bits);
            } else {
                put(atomicUpdate(address, op, T(get(m)), order));
            }
        };
        switch (size) {
        case 0: operate.template operator()<uint8_t>(); break;
        case 1: operate.template operator()<uint16_t>(); break;
        case 2: operate.template operator()<uint32_t>(); break;
        case 3: operate.template operator()<uint64_t>(); break;
        }
        return;
    }
    case Opcode::VectorLaneStructure: {
        const unsigned count = 1 + (word >> 21 & 1) + 2 * (word >> 13 & 1);
        const unsigned scale = word >> 14 & 3;
        const unsigned size = scale == 2 && (word & 0x400) ? 3 : scale;
        const unsigned bytes = 1u << size;
        const unsigned offset = ((word >> 30 & 1) << 3 | (word >> 10 & 7)) & ~(bytes - 1);
        const auto address = reg(state_, n, true);
        const bool load = word & (1u << 22);
        const auto *source = load ? static_cast<const uint8_t *>(readable(address, count * bytes)) : nullptr;
        auto *destination = load ? nullptr : static_cast<uint8_t *>(writable(address, count * bytes));
        for (unsigned i = 0; i < count; ++i) {
            auto *lane = reinterpret_cast<uint8_t *>(state_.v[(d + i) & 31].data()) + offset;
            if (load) std::memcpy(lane, source + i * bytes, bytes);
            else std::memcpy(destination + i * bytes, lane, bytes);
        }
        if (word & (1u << 23)) set(state_, n, address + (m == 31 ? count * bytes : get(m)), 64, true);
        return;
    }
    case Opcode::VectorReplicate: {
        const unsigned count = 1 + (word >> 21 & 1) + 2 * (word >> 13 & 1);
        const unsigned bytes = 1u << (word >> 10 & 3);
        const unsigned width = word >> 30 & 1 ? 16 : 8;
        const uint64_t address = reg(state_, n, true);
        const auto *source = static_cast<const uint8_t *>(readable(address, count * bytes));
        for (unsigned i = 0; i < count; ++i) {
            auto &vector = state_.v[(d + i) & 31];
            vector = {};
            for (unsigned offset = 0; offset < width; offset += bytes)
                std::memcpy(reinterpret_cast<uint8_t *>(vector.data()) + offset, source + i * bytes, bytes);
        }
        if (word & (1u << 23)) set(state_, n, address + (m == 31 ? count * bytes : get(m)), 64, true);
        return;
    }
    case Opcode::VectorStructure: {
        const unsigned form = word >> 12 & 15, width = word >> 30 & 1 ? 16 : 8;
        const unsigned bytes = 1u << (word >> 10 & 3);
        unsigned registers = 0;
        switch (form) {
        case 7: registers = 1; break;
        case 8: case 10: registers = 2; break;
        case 4: case 6: registers = 3; break;
        case 0: case 2: registers = 4; break;
        default: break;
        }
        if (!registers) break;
        const bool interleave = !(form & 3);
        if (interleave && width == 8 && bytes == 8) break;
        const bool load = word & (1u << 22);
        const uint64_t address = reg(state_, n, true);
        const unsigned count = registers * width;
        const auto *source = load ? static_cast<const uint8_t *>(readable(address, count)) : nullptr;
        auto *target = load ? nullptr : static_cast<uint8_t *>(writable(address, count));
        for (unsigned i = 0; i < registers; ++i) {
            auto &vector = state_.v[(d + i) & 31];
            if (load && width == 8) vector[1] = 0;
            auto *lanes = reinterpret_cast<uint8_t *>(vector.data());
            if (!interleave) {
                if (load) std::memcpy(lanes, source + i * width, width);
                else std::memcpy(target + i * width, lanes, width);
                continue;
            }
            for (unsigned j = 0; j < width; j += bytes) {
                const unsigned offset = j * registers + i * bytes;
                if (load) std::memcpy(lanes + j, source + offset, bytes);
                else std::memcpy(target + offset, lanes + j, bytes);
            }
        }
        if (word & (1u << 23)) set(state_, n, address + (m == 31 ? count : get(m)), 64, true);
        return;
    }
    case Opcode::VectorImmediate: {
        const unsigned mode = word >> 12 & 15;
        const bool invert = word >> 29 & 1, wide = word >> 30 & 1;
        const auto byte = uint8_t(((word >> 16 & 7) << 5) | (word >> 5 & 31));
        uint64_t value;
        if (mode < 8) {
            value = (uint64_t(byte) << (8 * (mode >> 1))) * 0x0000000100000001ull;
        } else if (mode < 12) {
            value = (uint64_t(byte) << (8 * ((mode >> 1) & 1))) * 0x0001000100010001ull;
        } else if (mode < 14) {
            const unsigned shift = 8 * (mode - 11);
            value = ((uint64_t(byte) << shift) | lowMask(shift)) * 0x0000000100000001ull;
        } else if (mode == 14 && invert) {
            value = 0;
            for (unsigned lane = 0; lane < 8; ++lane)
                if (byte >> lane & 1) value |= uint64_t{255} << (8 * lane);
        } else if (mode == 14) {
            value = byte * 0x0101010101010101ull;
        } else if (invert) {
            if (!wide) break;
            value = expandFloatImmediate(byte, true);
        } else {
            value = expandFloatImmediate(byte, false) * 0x0000000100000001ull;
        }
        if (mode < 14 && invert) value = ~value;
        if (mode < 12 && (mode & 1)) {
            for (unsigned lane = 0; lane < (wide ? 2u : 1u); ++lane) {
                auto &destination = state_.v[d][lane];
                destination = invert ? destination & value : destination | value;
            }
            if (!wide) state_.v[d][1] = 0;
        } else {
            state_.v[d] = {value, wide ? value : 0};
        }
        return;
    }
    case Opcode::PackedFloating:
        executePackedFloating(&state_, word);
        return;
    case Opcode::VectorRoundAway: {
        if (word & (1u << 22)) {
            auto lanes = std::bit_cast<std::array<double, 2>>(state_.v[n]);
            for (auto &lane : lanes) lane = std::round(lane);
            state_.v[d] = std::bit_cast<decltype(state_.v)::value_type>(lanes);
        } else {
            auto lanes = std::bit_cast<std::array<float, 4>>(state_.v[n]);
            unsigned count = word & (1u << 30) ? 4 : 2;
            for (unsigned i = 0; i < count; ++i) lanes[i] = std::round(lanes[i]);
            for (unsigned i = count; i < lanes.size(); ++i) lanes[i] = 0;
            state_.v[d] = std::bit_cast<decltype(state_.v)::value_type>(lanes);
        }
        return;
    }
    case Opcode::IndexedFloating:
        if (word >> 22 & 1) indexedFloating<double>(state_, word);
        else indexedFloating<float>(state_, word);
        return;
    case Opcode::VectorCompare:
        switch (word >> 22 & 3) {
        case 0: compareVector<int8_t>(state_, word); break;
        case 1: compareVector<int16_t>(state_, word); break;
        case 2: compareVector<int32_t>(state_, word); break;
        case 3: compareVector<int64_t>(state_, word); break;
        }
        return;
    case Opcode::VectorInteger:
        switch (word >> 22 & 3) {
        case 0: vectorInteger<uint8_t>(state_, word); break;
        case 1: vectorInteger<uint16_t>(state_, word); break;
        case 2: vectorInteger<uint32_t>(state_, word); break;
        case 3: vectorInteger<uint64_t>(state_, word); break;
        }
        return;
    case Opcode::VectorThreeInputBits: {
        const auto a = state_.v[n], b = state_.v[m], mask = state_.v[word >> 10 & 31];
        for (unsigned i = 0; i < 2; ++i)
            state_.v[d][i] = a[i] ^ ((word & (1u << 21)) ? (b[i] & ~mask[i]) : (b[i] ^ mask[i]));
        return;
    }
    case Opcode::VectorHalving:
    case Opcode::VectorDoubleMultiplyHigh:
    case Opcode::VectorSaturatingAdd: {
        const unsigned bits = 8u << (word >> 22 & 3);
        const unsigned total = word & (1u << 28) ? bits : (word & (1u << 30) ? 128 : 64);
        const bool multiply = operation.opcode == Opcode::VectorDoubleMultiplyHigh;
        const bool halving = operation.opcode == Opcode::VectorHalving;
        const bool sign = multiply || !(word & (1u << 29)), subtract = word & (1u << 13);
        const bool round = multiply ? bool(word & (1u << 29)) : halving && (word & (1u << 12));
        const __int128 minimum = sign ? -(__int128(1) << (bits - 1)) : 0;
        const __int128 maximum = lowMask(sign ? bits - 1 : bits);
        const auto left = state_.v[n], right = state_.v[m];
        std::array<uint64_t, 2> result{};
        for (unsigned at = 0; at < total; at += bits) {
            const auto l = (left[at / 64] >> (at % 64)) & lowMask(bits);
            const auto r = (right[at / 64] >> (at % 64)) & lowMask(bits);
            const __int128 a = sign ? __int128(signedField(l, bits)) : __int128(l);
            const __int128 b = sign ? __int128(signedField(r, bits)) : __int128(r);
            __int128 value;
            if (multiply) value = (a * b * 2 + (__int128(round) << (bits - 1))) >> bits;
            else {
                value = subtract ? a - b : a + b;
                if (halving) value = (value + int(round)) >> 1;
            }
            const auto clipped = halving ? value : std::clamp(value, minimum, maximum);
            if (clipped != value) state_.fpsr |= 1u << 27;
            result[at / 64] |= (uint64_t(clipped) & lowMask(bits)) << (at % 64);
        }
        state_.v[d] = result;
        return;
    }
    case Opcode::VectorAbsoluteDifference: {
        const unsigned bits = 8u << (word >> 22 & 3);
        const bool sign = !(word & (1u << 29)), high = word & (1u << 30);
        const bool wide = !(word & (1u << 10));
        const bool accumulate = wide ? !(word & (1u << 13)) : bool(word & (1u << 11));
        const unsigned outputBits = wide ? bits * 2 : bits;
        const unsigned total = wide || high ? 128 : 64;
        const auto left = state_.v[n], right = state_.v[m], previous = state_.v[d];
        std::array<uint64_t, 2> result{};
        for (unsigned out = 0; out < total; out += outputBits) {
            const unsigned at = wide ? out / 2 + (high ? 64 : 0) : out;
            const uint64_t l = (left[at / 64] >> (at % 64)) & lowMask(bits);
            const uint64_t r = (right[at / 64] >> (at % 64)) & lowMask(bits);
            const int64_t a = sign ? signedField(l,bits) : int64_t(l), b = sign ? signedField(r,bits) : int64_t(r);
            uint64_t delta = a > b ? uint64_t(a-b) : uint64_t(b-a);
            if (accumulate) delta += previous[out / 64] >> (out % 64);
            result[out / 64] |= (delta & lowMask(outputBits)) << (out % 64);
        }
        state_.v[d] = result;
        return;
    }
    case Opcode::VectorWidenPairAdd: {
        const unsigned bits = 8u << (word >> 22 & 3), width = bits * 2;
        const unsigned total = word & (1u << 30) ? 128 : 64;
        const bool sign = !(word & (1u << 29)), accumulate = word & (1u << 14);
        const auto input = state_.v[n], old = state_.v[d];
        std::array<uint64_t, 2> result{};
        for (unsigned at = 0; at < total; at += width) {
            const uint64_t pair = input[at / 64] >> (at % 64);
            const uint64_t lo = pair & lowMask(bits), hi = (pair >> bits) & lowMask(bits);
            uint64_t sum = sign ? uint64_t(signedField(lo,bits) + signedField(hi,bits)) : lo + hi;
            if (accumulate) sum += old[at / 64] >> (at % 64);
            result[at / 64] |= (sum & lowMask(width)) << (at % 64);
        }
        state_.v[d] = result;
        return;
    }
    case Opcode::PolynomialMultiply: {
        const unsigned half = word >> 30 & 1, bits = (word & (1u << 22)) ? 64 : 8;
        const uint64_t left = state_.v[n][half], right = state_.v[m][half];
        __uint128_t result = 0;
        for (unsigned at = 0; at < 64; at += bits) {
            const __uint128_t a = (left >> at) & lowMask(bits);
            const uint64_t b = right >> at;
            __uint128_t product = 0;
            for (unsigned i = 0; i < bits; ++i)
                product ^= (a << i) & (__uint128_t(0) - ((b >> i) & 1));
            result |= product << (at * 2);
        }
        state_.v[d] = {uint64_t(result), uint64_t(result >> 64)};
        return;
    }
    case Opcode::VectorWideMultiply:
    case Opcode::VectorWideAdd: {
        const unsigned bits = 8u << (word >> 22 & 3), wideBits = 2 * bits;
        const bool sign = !(word & (1u << 29)), high = word >> 30 & 1;
        const bool wideLeft = word & 0x1000, subtract = word & 0x2000;
        const auto left = state_.v[n], right = state_.v[m];
        const auto accumulator = state_.v[d];
        std::array<uint64_t, 2> result{};
        auto extended = [&](uint64_t v, unsigned lane) {
            const uint64_t element = (v >> (lane * bits)) & lowMask(bits);
            return sign ? uint64_t(signedField(element, bits)) : element;
        };
        for (unsigned i = 0; i < 128 / wideBits; ++i) {
            const unsigned offset = i * wideBits;
            const uint64_t a = wideLeft ? left[offset / 64] >> (offset % 64) : extended(left[high], i);
            const uint64_t b = extended(right[high], i);
            uint64_t value;
            if (operation.opcode == Opcode::VectorWideMultiply) {
                value = a * b;
                if (!(word & (1u << 14))) {
                    const uint64_t base = accumulator[offset / 64] >> (offset % 64);
                    value = subtract ? base - value : base + value;
                }
            } else value = subtract ? a - b : a + b;
            result[offset / 64] |= (value & lowMask(wideBits)) << (offset % 64);
        }
        state_.v[d] = result;
        return;
    }
    case Opcode::VectorWidenShift: {
        const unsigned imm = word >> 16 & 63, bits = std::bit_floor(imm), bytes = bits / 8;
        const bool isSigned = !(word & (1u << 29));
        const auto input = state_.v[n][word >> 30 & 1];
        std::array<uint64_t, 2> result{};
        for (unsigned i = 0; i < 8 / bytes; ++i) {
            uint64_t value = (input >> (i * bits)) & lowMask(bits);
            if (isSigned) value = uint64_t(signedField(value, bits));
            value <<= imm - bits;
            std::memcpy(reinterpret_cast<uint8_t *>(result.data()) + i * 2 * bytes, &value, 2 * bytes);
        }
        state_.v[d] = result;
        return;
    }
    case Opcode::VectorCountBits: {
        const auto input = std::bit_cast<std::array<uint8_t, 16>>(state_.v[n]);
        std::array<uint8_t, 16> result{};
        for (unsigned i = 0; i < (word >> 30 & 1 ? 16u : 8u); ++i) result[i] = std::popcount(input[i]);
        state_.v[d] = std::bit_cast<std::array<uint64_t, 2>>(result);
        return;
    }
    case Opcode::VectorAbsNeg: {
        const unsigned bits = 8u << (word >> 22 & 3);
        const bool wide = (word & (1u << 30)) && !(word & (1u << 28)), neg = word & (1u << 29);
        const auto input = state_.v[n];
        std::array<uint64_t, 2> result{};
        for (unsigned part = 0; part < (wide ? 2u : 1u); ++part) {
            for (unsigned offset = 0; offset < 64; offset += bits) {
                const auto lane = (input[part] >> offset) & lowMask(bits);
                const auto value = (neg || (lane >> (bits - 1))) ? -lane : lane;
                result[part] |= (value & lowMask(bits)) << offset;
            }
        }
        state_.v[d] = result;
        return;
    }
    case Opcode::VectorNarrowShift: {
        const unsigned imm = word >> 16 & 63, bits = std::bit_floor(imm), shift = bits * 2 - imm;
        const bool round = word & 0x800, upper = word & (1u << 30);
        const auto input = state_.v[n];
        uint64_t result = 0;
        for (unsigned i = 0; i < 64 / bits; ++i) {
            const unsigned offset = i * (bits * 2);
            const auto lane = (input[offset / 64] >> (offset % 64)) & lowMask(bits * 2);
            const auto reduced = (lane >> shift) + (round ? (lane >> (shift - 1)) & 1 : 0);
            result |= (reduced & lowMask(bits)) << (i * bits);
        }
        if (upper) state_.v[d][1] = result;
        else state_.v[d] = {result, 0};
        return;
    }
    case Opcode::VectorSaturatingNarrowShift: {
        const unsigned imm = word >> 16 & 63, bits = std::bit_floor(imm), shift = bits * 2 - imm;
        const bool round = word & 0x800, upper = word & (1u << 30);
        const bool toUnsignedOnly = (word & 0xbf80fc00) == 0x2f008400 ||
                                    (word & 0xbf80fc00) == 0x2f008c00;
        const bool sign = !(word & (1u << 29)) || toUnsignedOnly; // signed source
        const bool signedResult = !(word & (1u << 29));            // signed narrow result
        const __int128 minimum = signedResult ? -(__int128(1) << (bits - 1)) : 0;
        const __int128 maximum = signedResult ? (__int128(1) << (bits - 1)) - 1
                                              : (__int128(1) << bits) - 1;
        const auto input = state_.v[n];
        uint64_t result = 0;
        for (unsigned i = 0; i < 64 / bits; ++i) {
            const unsigned offset = i * (bits * 2);
            const uint64_t raw = (input[offset / 64] >> (offset % 64)) & lowMask(bits * 2);
            __int128 value = sign ? __int128(signedField(raw, bits * 2)) : __int128(raw);
            if (round) value += __int128(1) << (shift - 1);
            value >>= shift;
            if (value < minimum) { value = minimum; state_.fpsr |= 1u << 27; }
            if (value > maximum) { value = maximum; state_.fpsr |= 1u << 27; }
            result |= (uint64_t(value) & lowMask(bits)) << (i * bits);
        }
        if (upper) state_.v[d][1] = result;
        else state_.v[d] = {result, 0};
        return;
    }
    case Opcode::VectorIndexedMultiply: {
        const unsigned size = word >> 22 & 3, laneBits = 8u << size;
        const unsigned index = size == 1 ? (((word >> 11) & 1) << 2 | ((word >> 20) & 3))
                              : size == 2 ? (((word >> 11) & 1) << 1 | ((word >> 21) & 1))
                                          : (word >> 11 & 7);
        const unsigned source = size == 1 ? (word >> 16 & 15) : (word >> 16 & 31);
        const auto scalarVector = state_.v[source & 31];
        const auto scalar = (scalarVector[(index * laneBits) / 64] >> ((index * laneBits) % 64)) & lowMask(laneBits);
        const auto lanes = state_.v[n];
        const bool accumulate = word & (1u << 29), subtract = word & 0x4000;
        const unsigned count = (word & (1u << 30)) ? 2 : 1;
        for (unsigned part = 0; part < count; ++part)
            for (unsigned offset = 0; offset < 64; offset += laneBits) {
                const auto lane = (lanes[part] >> offset) & lowMask(laneBits);
                const auto old = (state_.v[d][part] >> offset) & lowMask(laneBits);
                auto value = accumulate ? (subtract ? old - lane * scalar : old + lane * scalar)
                                        : lane * scalar;
                state_.v[d][part] = (state_.v[d][part] & ~(lowMask(laneBits) << offset)) |
                                    ((value & lowMask(laneBits)) << offset);
            }
        return;
    }
    case Opcode::VectorShift: {
        const unsigned bits = 8u << (word >> 22 & 3);
        const bool wide = (word & (1u << 30)) && !(word & (1u << 28)), sign = !(word & (1u << 29));
        const bool round = word & (1u << 12);
        const auto value = state_.v[n], shifts = state_.v[m];
        std::array<uint64_t, 2> result{};
        for (unsigned part = 0; part < (wide ? 2u : 1u); ++part) {
            for (unsigned offset = 0; offset < 64; offset += bits) {
                const auto lane = (value[part] >> offset) & lowMask(bits);
                const int shift = int(signedField(shifts[part] >> offset, 8));
                uint64_t shifted = 0;
                if (shift < 0) {
                    const unsigned amount = -shift;
                    if (round && amount > bits) continue;
                    if (sign) shifted = signedField(lane, bits) >> std::min(amount, bits - 1);
                    else if (amount < bits) shifted = lane >> amount;
                    // Add the last discarded bit after the shift to avoid overflowing a full lane.
                    if (round) shifted += (lane >> (amount - 1)) & 1;
                } else if (unsigned(shift) < bits) shifted = lane << shift;
                result[part] |= (shifted & lowMask(bits)) << offset;
            }
        }
        state_.v[d] = result;
        return;
    }
    case Opcode::VectorImmediateShift: {
        const unsigned imm = word >> 16 & 127, bits = std::bit_floor(imm);
        const bool sli = (word & 0xaf80fc00) == 0x2f005400;
        const bool sri = (word & 0xaf80fc00) == 0x2f004400;
        const bool left = sli || ((word & (1u << 14)) && !sri);
        const bool sign = !(word & (1u << 29));
        const bool wide = (word & (1u << 30)) && !(word & (1u << 28));
        const unsigned amount = left ? imm - bits : 2 * bits - imm;
        const auto input = state_.v[n];
        const auto old = state_.v[d];
        std::array<uint64_t, 2> result{};
        for (unsigned part = 0; part < (wide ? 2u : 1u); ++part) {
            for (unsigned offset = 0; offset < 64; offset += bits) {
                const auto lane = (input[part] >> offset) & lowMask(bits);
                const auto original = (old[part] >> offset) & lowMask(bits);
                auto shifted = left ? lane << amount : sign
                    ? uint64_t(signedField(lane, bits) >> std::min(amount, bits - 1))
                    : amount < bits ? lane >> amount : 0;
                if (sli)
                    shifted |= original & lowMask(amount);            // keep destination low bits
                else if (sri)
                    shifted |= original & ~lowMask(bits - amount);    // keep destination high bits
                else if (!left) {
                    if (word & (1u << 13)) shifted += (lane >> (amount - 1)) & 1;
                    if (word & (1u << 12)) shifted += original;
                }
                result[part] |= (shifted & lowMask(bits)) << offset;
            }
        }
        state_.v[d] = result;
        return;
    }
    case Opcode::AesRound: {
        const unsigned operation = word >> 12 & 3;
        static const bool accelerated = __builtin_cpu_supports("aes");
        state_.v[d] = accelerated ? aes::hardware(operation, state_.v[d], state_.v[n])
                                  : aes::software(operation, state_.v[d], state_.v[n]);
        return;
    }
    case Opcode::Sha1: {
        using Words = std::array<uint32_t, 4>;
        const auto source = std::bit_cast<Words>(state_.v[n]);
        if ((word & 0xfffffc00) == 0x5e280800) { // SHA1H
            state_.v[d] = {std::rotr(source[0], 2), 0};
            return;
        }
        const auto destination = std::bit_cast<Words>(state_.v[d]);
        const unsigned operation = word >> 12 & 3;
        Words result;
        if ((word & 0xfffffc00) == 0x5e281800) { // SHA1SU1
            for (unsigned lane = 0; lane < 3; ++lane)
                result[lane] = std::rotl(destination[lane] ^ source[lane + 1], 1);
            result[3] = std::rotl(destination[3] ^ result[0], 1);
        } else if (operation == 3) { // SHA1SU0
            const Words shifted{destination[2], destination[3], source[0], source[1]};
            const auto last = std::bit_cast<Words>(state_.v[m]);
            for (unsigned lane = 0; lane < 4; ++lane)
                result[lane] = shifted[lane] ^ destination[lane] ^ last[lane];
        } else {
            auto [a, b, c, delta] = destination;
            uint32_t e = source[0];
            for (uint32_t input : std::bit_cast<Words>(state_.v[m])) {
                uint32_t logic;
                if (operation == 0) logic = (b & c) | (~b & delta);
                else if (operation == 2) logic = (b & c) | (b & delta) | (c & delta);
                else logic = b ^ c ^ delta;
                const auto head = std::rotl(a, 5) + logic + e + input;
                e = delta;
                delta = c;
                c = std::rotr(b, 2);
                b = a;
                a = head;
            }
            result = {a, b, c, delta};
        }
        state_.v[d] = std::bit_cast<std::array<uint64_t, 2>>(result);
        return;
    }
    case Opcode::Sha256: {
        using Words = std::array<uint32_t, 4>;
        const auto destination = std::bit_cast<Words>(state_.v[d]);
        const auto source = std::bit_cast<Words>(state_.v[n]);
        const unsigned operation = word >> 12 & 7;
        Words result;
        if (operation == 2) { // SHA256SU0
            const auto schedule0 = [](uint32_t value) {
                return std::rotr(value, 7) ^ std::rotr(value, 18) ^ (value >> 3);
            };
            for (unsigned lane = 0; lane < 3; ++lane)
                result[lane] = destination[lane] + schedule0(destination[lane + 1]);
            result[3] = destination[3] + schedule0(source[0]);
        } else if (operation == 6) { // SHA256SU1
            const auto last = std::bit_cast<Words>(state_.v[m]);
            const auto schedule1 = [](uint32_t value) {
                return std::rotr(value, 17) ^ std::rotr(value, 19) ^ (value >> 10);
            };
            result[0] = destination[0] + source[1] + schedule1(last[2]);
            result[1] = destination[1] + source[2] + schedule1(last[3]);
            result[2] = destination[2] + source[3] + schedule1(result[0]);
            result[3] = destination[3] + last[0] + schedule1(result[1]);
        } else {
            const bool second = operation == 5; // SHA256H2 updates EFGH instead of ABCD.
            auto [a, b, c, delta] = second ? source : destination;
            auto [e, f, g, h] = second ? destination : source;
            for (uint32_t input : std::bit_cast<Words>(state_.v[m])) {
                const auto sigma0 = std::rotr(a, 2) ^ std::rotr(a, 13) ^ std::rotr(a, 22);
                const auto sigma1 = std::rotr(e, 6) ^ std::rotr(e, 11) ^ std::rotr(e, 25);
                const auto choose = (e & f) ^ (~e & g);
                const auto majority = (a & b) ^ (a & c) ^ (b & c);
                const auto sum = h + sigma1 + choose + input;
                h = g; g = f; f = e; e = delta + sum;
                delta = c; c = b; b = a; a = sum + sigma0 + majority;
            }
            result = second ? Words{e, f, g, h} : Words{a, b, c, delta};
        }
        state_.v[d] = std::bit_cast<std::array<uint64_t, 2>>(result);
        return;
    }
    case Opcode::VectorReverse: {
        const unsigned bits = 8u << (word >> 22 & 3);
        const unsigned group = (word & 0x1000) ? 16 : (word >> 29 & 1) ? 32 : 64;
        const auto input = state_.v[n];
        std::array<uint64_t, 2> result{};
        for (unsigned half = 0; half < (word >> 30 & 1 ? 2u : 1u); ++half)
            for (unsigned at = 0; at < 64; at += bits)
                result[half] |= ((input[half] >> (at ^ (group - bits))) & lowMask(bits)) << at;
        state_.v[d] = result;
        return;
    }
    case Opcode::VectorNot:
        state_.v[d] = {~state_.v[n][0], (word & (1u << 30)) ? ~state_.v[n][1] : 0};
        return;
    case Opcode::VectorReverseBits: {
        const auto input = state_.v[n];
        std::array<uint64_t, 2> result{};
        for (unsigned i = 0; i < (word & (1u << 30) ? 2u : 1u); ++i) {
            auto x = input[i];
            constexpr uint64_t pairs = 0x5555555555555555ULL, groups = 0x3333333333333333ULL;
            constexpr uint64_t nibbles = 0x0f0f0f0f0f0f0f0fULL;
            x = ((x >> 1) & pairs) | ((x & pairs) << 1);
            x = ((x >> 2) & groups) | ((x & groups) << 2);
            result[i] = ((x >> 4) & nibbles) | ((x & nibbles) << 4);
        }
        state_.v[d] = result;
        return;
    }
    case Opcode::VectorSaturatingNarrow: {
        const unsigned bits = 8u << (word >> 22 & 3);
        const bool scalar = word & (1u << 28);
        const bool upper = !scalar && (word & (1u << 30));
        const bool unsignedResult = word & (1u << 29);
        const bool unsignedInput = unsignedResult && (word & (1u << 14));
        const auto input = state_.v[n];
        uint64_t packed = 0;
        for (unsigned at = 0; at < (scalar ? bits : 64u); at += bits) {
            const auto raw = (input[at * 2 / 64] >> (at * 2 % 64)) & lowMask(bits * 2);
            uint64_t lane;
            if (unsignedInput) {
                lane = std::min(raw, lowMask(bits));
                if (lane != raw) state_.fpsr |= 1u << 27;
            } else {
                const auto value = signedField(raw, bits * 2);
                const int64_t minimum = unsignedResult ? 0 : -(int64_t(1) << (bits - 1));
                const int64_t maximum = int64_t(lowMask(unsignedResult ? bits : bits - 1));
                const auto clamped = std::clamp(value, minimum, maximum);
                if (clamped != value) state_.fpsr |= 1u << 27;
                lane = uint64_t(clamped) & lowMask(bits);
            }
            packed |= lane << at;
        }
        if (!upper) state_.v[d] = {};
        state_.v[d][upper] = packed;
        return;
    }
    case Opcode::VectorTableLookup: {
        const unsigned count = (word >> 13 & 3) + 1, width = word & (1u << 30) ? 16 : 8;
        const auto indices = std::bit_cast<std::array<uint8_t,16>>(state_.v[m]);
        const auto previous = std::bit_cast<std::array<uint8_t,16>>(state_.v[d]);
        std::array<uint8_t,16> result{};
        for (unsigned i = 0; i < width; ++i) {
            const unsigned at = indices[i];
            if (at < count * 16)
                result[i] = uint8_t(state_.v[(n + at / 16) & 31][at / 8 % 2] >> ((at % 8) * 8));
            else if (word & (1u << 12)) result[i] = previous[i];
        }
        state_.v[d] = std::bit_cast<std::array<uint64_t,2>>(result);
        return;
    }
    case Opcode::VectorExtract: {
        const unsigned width = word >> 30 & 1 ? 16 : 8, start = word >> 11 & 15;
        auto left = std::bit_cast<std::array<uint8_t, 16>>(state_.v[n]);
        auto right = std::bit_cast<std::array<uint8_t, 16>>(state_.v[m]);
        std::array<uint8_t, 16> result{};
        std::memcpy(result.data(), left.data() + start, width - start);
        std::memcpy(result.data() + width - start, right.data(), start);
        state_.v[d] = std::bit_cast<std::array<uint64_t, 2>>(result);
        return;
    }
    case Opcode::VectorPairAdd: {
        const auto left = state_.v[n], right = state_.v[m];
        if (word & (1u << 28)) {
            state_.v[d] = {left[0] + left[1], 0};
            return;
        }
        const unsigned bits = 8u << (word >> 22 & 3);
        const unsigned lanes = (word >> 30 & 1 ? 128 : 64) / bits;
        const auto mask = lowMask(bits);
        std::array<uint64_t, 2> result{};
        for (unsigned i = 0; i < lanes; ++i) {
            const auto &input = i < lanes / 2 ? left : right;
            const unsigned first = (2 * i % lanes) * bits, second = first + bits;
            const uint64_t sum = (input[first / 64] >> (first % 64)) + (input[second / 64] >> (second % 64));
            result[i * bits / 64] |= (sum & mask) << (i * bits % 64);
        }
        state_.v[d] = result;
        return;
    }
    case Opcode::VectorSum: {
        const unsigned bits = 8u << (word >> 22 & 3);
        const unsigned count = (word >> 30 & 1 ? 128 : 64) / bits;
        const bool widen = !(word & (1u << 15)), sign = widen && !(word & (1u << 29));
        const auto input = state_.v[n];
        uint64_t sum = 0;
        for (unsigned i = 0; i < count; ++i) {
            auto lane = (input[i * bits / 64] >> (i * bits % 64)) & lowMask(bits);
            sum += sign ? uint64_t(signedField(lane, bits)) : lane;
        }
        state_.v[d] = {sum & lowMask(widen ? bits * 2 : bits), 0};
        return;
    }
    case Opcode::VectorMinMax: {
        const unsigned bits = 8u << (word >> 22 & 3);
        const unsigned vectorBits = (word & (1u << 30)) ? 128 : 64;
        const uint64_t mask = lowMask(bits);
        const uint64_t signBit = (word & (1u << 29)) ? 0 : uint64_t{1} << (bits - 1);
        const bool minimum = word & (1u << 16);
        const auto input = state_.v[n];
        uint64_t best = (input[0] & mask) ^ signBit;
        for (unsigned at = bits; at < vectorBits; at += bits) {
            const uint64_t lane = ((input[at / 64] >> (at % 64)) & mask) ^ signBit;
            best = minimum ? std::min(best, lane) : std::max(best, lane);
        }
        state_.v[d] = {best ^ signBit, 0};
        return;
    }
    case Opcode::VectorNarrowWiden: {
        const bool upper = word >> 30 & 1;
        const auto input = state_.v[n];
        if ((word & 0xbfffec00) == 0x0e616800) {
            if (word & 0x1000) { // FCVTL / FCVTL2
                const auto a = std::bit_cast<std::array<float, 4>>(input);
                const unsigned i = upper ? 2 : 0;
                const std::array<double, 2> result{a[i], a[i + 1]};
                state_.v[d] = std::bit_cast<decltype(input)>(result);
            } else { // FCVTN / FCVTN2
                const auto a = std::bit_cast<std::array<double, 2>>(input);
                const std::array<float, 2> result{float(a[0]), float(a[1])};
                if (!upper) state_.v[d] = {};
                state_.v[d][upper] = std::bit_cast<uint64_t>(result);
            }
        } else { // XTN / XTN2 keep the low half of each source element.
            const unsigned bytes = 1u << (word >> 22 & 3);
            const auto *from = reinterpret_cast<const uint8_t *>(input.data());
            if (!upper) state_.v[d] = {};
            auto *out = reinterpret_cast<uint8_t *>(&state_.v[d][upper]);
            for (unsigned i = 0; i < 8; i += bytes) std::memcpy(out+i, from+2*i, bytes);
        }
        return;
    }
    case Opcode::VectorCopy: {
        const unsigned index = word >> 16 & 31;
        const unsigned shift = std::countr_zero(index);
        if (shift > 3) break;
        const unsigned bytes = 1u << shift, lane = index >> (shift + 1);
        const unsigned imm4 = word >> 11 & 15;
        const bool wide = word >> 30 & 1;
        auto *dest = reinterpret_cast<uint8_t *>(state_.v[d].data());
        const auto *source = reinterpret_cast<const uint8_t *>(state_.v[n].data());
        uint64_t value = 0;
        if (word >> 29 & 1) { // INS (element)
            if (!wide || (imm4 & (bytes - 1))) break;
            std::memcpy(&value, source + (imm4 >> shift) * bytes, bytes);
            std::memcpy(dest + lane * bytes, &value, bytes);
        } else if (imm4 == 3 && wide) { // INS (general)
            value = get(n);
            std::memcpy(dest + lane * bytes, &value, bytes);
        } else if (imm4 == 0 || imm4 == 1) { // DUP (element/general)
            if (!wide && bytes == 8) break;
            if (imm4) value = get(n);
            else std::memcpy(&value, source + lane * bytes, bytes);
            state_.v[d] = {};
            if (word & (1u << 28)) {
                state_.v[d][0] = value;
                return;
            }
            for (unsigned offset = 0; offset < (wide ? 16u : 8u); offset += bytes)
                std::memcpy(dest + offset, &value, bytes);
        } else if (imm4 == 5 || imm4 == 7) { // SMOV / UMOV
            const bool sign = imm4 == 5;
            if (sign ? bytes >= (wide ? 8u : 4u) : wide != (bytes == 8)) break;
            std::memcpy(&value, source + lane * bytes, bytes);
            set(state_, d, sign ? uint64_t(signedField(value, bytes * 8)) : value, wide ? 64 : 32);
        } else break;
        return;
    }
    case Opcode::VectorPermute: {
        const unsigned bytes = 1u << (word >> 22 & 3);
        const unsigned lanes = (word >> 30 & 1 ? 16 : 8) / bytes;
        const unsigned variant = word >> 14 & 1, kind = word >> 12 & 3;
        std::array<uint64_t, 2> result{};
        for (unsigned i = 0; i < lanes; ++i) {
            unsigned source = i & 1, lane;
            if (kind == 1) { // UZP collects even or odd elements from each operand.
                source = i >= lanes / 2;
                lane = (i % (lanes / 2)) * 2 + variant;
            } else if (kind == 2) { // TRN interleaves the even or odd elements.
                lane = (i & ~1u) + variant;
            } else { // ZIP interleaves the lower or upper half of both operands.
                lane = i / 2 + variant * (lanes / 2);
            }
            const auto *from = reinterpret_cast<const uint8_t *>(state_.v[source ? m : n].data());
            std::memcpy(reinterpret_cast<uint8_t *>(result.data()) + i * bytes, from + lane * bytes, bytes);
        }
        state_.v[d] = result;
        return;
    }
    case Opcode::VectorInsertBits:
    case Opcode::VectorLogical: {
        unsigned op = ((word >> 29 & 1) << 2) | (word >> 22 & 3);
        const unsigned lanes = word >> 30 & 1 ? 2 : 1;
        std::array<uint64_t, 2> result{};
        for (unsigned i = 0; i < lanes; ++i) {
            auto a = state_.v[n][i], b = state_.v[m][i], old = state_.v[d][i];
            switch (op) {
            case 0: result[i] = a & b; break;
            case 1: result[i] = a & ~b; break;
            case 2: result[i] = a | b; break;
            case 3: result[i] = a | ~b; break;
            case 4: result[i] = a ^ b; break;
            case 5: result[i] = (a & old) | (b & ~old); break;
            case 6: result[i] = (a & b) | (old & ~b); break;
            case 7: result[i] = (old & b) | (a & ~b); break;
            }
        }
        state_.v[d] = result;
        return;
    }
    case Opcode::PointerAuth:
        pointerAuth(state_, word);
        return;
    case Opcode::Hint:
        if (word == 0xd503203f || word == 0xd503205f)
            // YIELD/WFE are scheduling hints. WFE may wake spuriously; this
            // bounded pause never blocks a thread holding the execution lock.
            __builtin_ia32_pause();
        else if ((word & 0xfffff01f) == 0xd503201f)
            // SEV, SEVL and unimplemented architectural hints are NOPs.
            return;
        else if ((word & 0xfffff0ff) == 0xd503305f)
            clearExclusive();
        else if (word != 0xd503201f)
            std::atomic_thread_fence(std::memory_order_seq_cst);
        return;
    case Opcode::SystemRegister: {
        const auto reg = word & ~31u;
        if (reg == 0xd53bd060) {
            set(state_, d, threadPointer(), 64);
            return;
        }
        // Match the guest's 1:1 mach_timebase_info. Expose a single monotonic
        // timeline through both generic counters and report its frequency.
        if (reg == 0xd53be000 || reg == 0xd53be020 || reg == 0xd53be040) {
            constexpr uint64_t frequency = 1'000'000'000;
            uint64_t value = frequency;
            if (reg != 0xd53be000) {
                struct timespec time;
                if (::clock_gettime(CLOCK_MONOTONIC_RAW, &time) != 0)
                    throw Error("host_clock", "cannot read the monotonic clock", "host");
                value = uint64_t(time.tv_sec) * frequency + uint64_t(time.tv_nsec);
            }
            set(state_, d, value, 64);
            return;
        }
        if ((word & 0xffdfffe0) == 0xd51b4200) {
            if (word & (1u << 21)) set(state_, d, state_.nzcv, 64);
            else state_.nzcv = uint32_t(get(d)) & 0xf0000000u;
            return;
        }
        uint32_t &value = word & 32 ? state_.fpsr : state_.fpcr;
        if (word & (1u << 21))
            set(state_, d, value, 64);
        else
            value = uint32_t(get(d));
        return;
    }
    case Opcode::Unknown:
        break;
    }
    unsupported(word);
}
} // namespace mine::arm64
