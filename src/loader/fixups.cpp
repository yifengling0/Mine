// SPDX-License-Identifier: MIT
#include "image.hpp"
#include <algorithm>
#include <array>
#include <cstring>
#include <limits>
#include <set>
#include <tuple>

namespace mine {
namespace {
struct Stream {
    Bytes bytes;
    uint64_t pos = 0;
    uint8_t byte() {
        return bytes.u8(pos++);
    }
    uint64_t uleb() {
        uint64_t v = 0;
        for (unsigned shift = 0; shift < 64; shift += 7) {
            auto c = byte();
            if (shift == 63 && (c & 0xfe))
                malformed("ULEB128 overflow");
            v |= uint64_t(c & 127) << shift;
            if (!(c & 128))
                return v;
        }
        malformed("unterminated ULEB128");
    }
    int64_t sleb() {
        uint64_t v = 0;
        unsigned shift = 0;
        uint8_t c;
        do {
            c = byte();
            if (shift == 63 && c != 0 && c != 127)
                malformed("SLEB128 overflow");
            v |= uint64_t(c & 127) << shift;
            shift += 7;
        } while ((c & 128) && shift < 64);
        if (c & 128)
            malformed("unterminated SLEB128");
        if (shift < 64 && (c & 64))
            v |= (~uint64_t(0)) << shift;
        return static_cast<int64_t>(v);
    }
    std::string_view string_view() {
        auto s = bytes.str_view(pos, bytes.data.size());
        pos += s.size() + 1;
        return s;
    }
    std::string string() { return std::string(string_view()); }
};
void advance(uint64_t &offset, uint64_t step) {
    if (step > UINT64_MAX - offset)
        malformed("fixup offset overflow");
    offset += step;
}
void bind_delta(uint64_t &offset, uint64_t delta) {
    // LLD groups bindings by symbol, not address, and encodes backward moves
    // as unsigned offset differences in ULEB128. Apply the specified uint64_t
    // arithmetic; image.location still bounds-checks every actual pointer write.
    offset += delta;
}
uint64_t readptr(const uint8_t *p) {
    uint64_t v;
    std::memcpy(&v, p, 8);
    return v;
}
void writeptr(uint8_t *p, uint64_t v) {
    std::memcpy(p, &v, 8);
}
} // namespace
void read_image_exports(Image &image) {
    auto r = image.file.exports;
    if (!r.size) {
        for (auto &s : image.file.symbols)
            if (!(s.type & 0xe0) && (s.type & 1) && ((s.type & 14) == 14 || (s.type & 14) == 2))
                image.exports.emplace(s.name,
                                      Export{(s.type & 14) == 2 ? s.value : image.slide + s.value,
                                             uint64_t((s.desc & 0x80) ? 4 : 0),
                                             0,
                                             {}});
        return;
    }
    auto bytes = image.file.range_bytes(r);
    constexpr size_t maxName = 4096;
    // The trie is depth-bounded. Keep the current ancestry and prefix without
    // allocating a set node or copying the full name for each edge.
    std::array<uint64_t, 257> ancestry;
    std::string name;
    size_t nodes = 0;
    auto walk = [&](auto &&self, uint64_t offset, size_t depth) -> void {
        if (++nodes > 100000 || depth == ancestry.size())
            malformed("export trie exceeds limits");
        auto last = ancestry.begin() + depth;
        if (std::find(ancestry.begin(), last, offset) != last)
            malformed("cyclic export trie");
        *last = offset;
        Stream s{bytes, offset};
        auto n = s.uleb();
        auto terminal = s.pos;
        bytes.check(terminal, n);
        if (n) {
            if (name.empty())
                malformed("empty export name in trie");
            Stream t{bytes.sub(terminal, n)};
            Export e;
            e.flags = t.uleb();
            if (e.flags & 8) {
                e.ordinal = t.uleb();
                e.import_name = t.string();
            } else {
                auto value = t.uleb();
                auto kind = e.flags & 3;
                if (kind > 2)
                    throw Error("export_kind", "unsupported export kind");
                e.value = kind == 2 ? value : image.header + value;
                if (kind != 2)
                    image.address(e.value - image.slide);
                if (e.flags & 16)
                    t.uleb();
            }
            if (t.pos != n)
                malformed("invalid export terminal payload");
            if (!image.exports.emplace(name, std::move(e)).second)
                malformed("duplicate export in trie");
        }
        s.pos = terminal + n;
        auto count = s.byte();
        const auto prefixLength = name.size();
        for (unsigned i = 0; i < count; ++i) {
            auto edge = s.string_view();
            // An empty edge preserves the prefix; its child can export the prefix itself.
            auto child = s.uleb();
            if (edge.size() > maxName - prefixLength)
                malformed("export trie exceeds limits");
            name.append(edge);
            self(self, child, depth + 1);
            name.resize(prefixLength);
        }
    };
    walk(walk, 0, 0);
}
void rebase_image(Image &image) {
    auto r = image.file.rebase;
    if (!r.size)
        return;
    Stream s{image.file.range_bytes(r)};
    size_t segment = SIZE_MAX;
    uint64_t off = 0;
    unsigned type = 0;
    auto one = [&]() {
        if (type != 1)
            throw Error("rebase_type", "only pointer rebases are supported");
        auto p = image.location(segment, off);
        writeptr(p, readptr(p) + image.slide);
        advance(off, 8);
    };
    auto repeat = [&](uint64_t count, uint64_t skip) {
        if (count > image.mapping_size / 8)
            malformed("excessive rebase count");
        for (uint64_t i = 0; i < count; ++i) {
            one();
            advance(off, skip);
        }
    };
    while (s.pos < s.bytes.data.size()) {
        auto byte = s.byte();
        auto op = byte & 0xf0, imm = byte & 15;
        switch (op) {
        case 0:
            return;
        case 0x10:
            type = imm;
            break;
        case 0x20:
            segment = imm;
            off = s.uleb();
            break;
        case 0x30:
            advance(off, s.uleb());
            break;
        case 0x40:
            advance(off, imm * 8);
            break;
        case 0x50:
            repeat(imm, 0);
            break;
        case 0x60:
            repeat(s.uleb(), 0);
            break;
        case 0x70:
            one();
            advance(off, s.uleb());
            break;
        case 0x80: {
            auto n = s.uleb();
            auto skip = s.uleb();
            repeat(n, skip);
            break;
        }
        default:
            throw Error("rebase_opcode", "unsupported dyld rebase opcode " + std::to_string(op));
        }
    }
    // A complete final instruction may terminate at the declared range end.
    // Stream reads still reject truncated operands before reaching this point.
}
namespace {
template <bool collect_only, typename Visitor>
void walk_bind_stream(const MachO &file, Range r, bool lazy, bool weak_stream,
                      uint64_t max_slots, Visitor visit) {
    if (!r.size)
        return;
    Stream s{file.range_bytes(r)};
    size_t segment = SIZE_MAX;
    uint64_t off = 0;
    int ordinal = weak_stream ? -3 : 0;
    unsigned type = 1, flags = 0;
    int64_t addend = 0;
    std::string name;
    uint64_t record = 0;
    auto one = [&]() {
        if (type != 1)
            throw Error("bind_type", "only pointer binds are supported");
        if (name.empty())
            malformed("bind without symbol");
        visit(segment, off, record, name, weak_stream ? -3 : ordinal, (flags & 1) != 0, addend);
        advance(off, 8);
    };
    while (s.pos < s.bytes.data.size()) {
        auto byte = s.byte();
        auto op = byte & 0xf0, imm = byte & 15;
        switch (op) {
        case 0:
            if (!lazy)
                return;
            record = s.pos;
            segment = SIZE_MAX;
            off = 0;
            ordinal = 0;
            type = 1;
            flags = 0;
            addend = 0;
            name.clear();
            break;
        case 0x10:
            ordinal = imm;
            break;
        case 0x20: {
            auto n = s.uleb();
            if (n > INT32_MAX)
                malformed("bind ordinal overflow");
            ordinal = int(n);
            break;
        }
        case 0x30:
            ordinal = imm ? int(imm) - 16 : 0;
            break;
        case 0x40:
            flags = imm;
            name = s.string();
            break;
        case 0x50:
            type = imm;
            break;
        case 0x60:
            addend = s.sleb();
            break;
        case 0x70:
            segment = imm;
            off = s.uleb();
            break;
        case 0x80:
            bind_delta(off, s.uleb());
            break;
        case 0x90:
            one();
            break;
        case 0xa0:
            one();
            bind_delta(off, s.uleb());
            break;
        case 0xb0:
            one();
            advance(off, imm * 8);
            break;
        case 0xc0: {
            auto count = s.uleb();
            auto skip = s.uleb();
            if (count > max_slots)
                malformed("excessive bind count");
            if constexpr (collect_only) {
                if (count) {
                    one();
                    // One import covers the repeated slots; keep the next offset.
                    bind_delta(off, skip + (count - 1) * (8 + skip));
                }
            } else {
                for (uint64_t i = 0; i < count; ++i) {
                    one();
                    bind_delta(off, skip);
                }
            }
            break;
        }
        default:
            throw Error("bind_opcode", "unsupported dyld bind opcode " + std::to_string(op));
        }
    }
    // A complete instruction may end at the declared stream boundary.
    // Stream operand reads still reject truncated ULEB/SLEB/string data.
}
} // namespace

std::vector<MachOImport> MachO::legacy_imports() const {
    std::set<std::tuple<std::string, int, bool>> seen;
    std::vector<MachOImport> imports;
    auto collect = [&](size_t, uint64_t, uint64_t, const std::string &name, int ordinal,
                       bool weak, int64_t addend) {
        if (seen.emplace(name, ordinal, weak).second)
            imports.push_back({name, ordinal, weak, addend});
    };
    walk_bind_stream<true>(*this, bind, false, false, UINT64_MAX, collect);
    walk_bind_stream<true>(*this, lazy_bind, true, false, UINT64_MAX, collect);
    walk_bind_stream<true>(*this, weak_bind, false, true, UINT64_MAX, collect);
    return imports;
}

void bind_image(Image &image, Range r, bool lazy, bool weak_stream, bool defer, const ImportResolver &resolve) {
    if (!r.size)
        return;
    uintptr_t helper_start = 0, helper_size = 0;
    if (defer)
        for (const auto &seg : image.file.segments)
            for (const auto &section : seg.sections)
                if ((seg.prot & 4) && section.name == "__stub_helper") {
                    helper_start = image.slide + section.address;
                    helper_size = section.size;
                }
    auto apply = [&](size_t segment, uint64_t off, uint64_t record, const std::string &name,
                     int ordinal, bool weak, int64_t addend) {
        auto p = image.location(segment, off);
        // Only writable, rebased linker helper slots support first-call patching.
        // Other lazy-stream layouts retain their existing eager fixup behavior.
        auto helper = readptr(p);
        if (defer && helper >= helper_start && helper - helper_start < helper_size &&
            (image.file.segments[segment].prot & 2) && !(reinterpret_cast<uintptr_t>(p) % 8)) {
            if (ordinal > int(image.deps.size()) || ordinal < -3)
                malformed("lazy bind ordinal out of range");
            LazyBind binding{reinterpret_cast<uintptr_t *>(p), helper, name, ordinal, addend, weak};
            if (!image.lazy_binds.emplace(record, std::move(binding)).second)
                malformed("multiple lazy pointers for one stub helper record");
            return;
        }
        auto value = resolve(image, name, ordinal, weak, addend == 0);
        writeptr(p, value ? *value + addend : 0);
    };
    walk_bind_stream<false>(image.file, r, lazy, weak_stream, image.mapping_size / 8, apply);
}
void fixup_chained_image(Image &image, const ImportResolver &resolve, const PointerSigner &sign) {
    auto r = image.file.chained;
    if (!r.size)
        return;
    auto b = image.file.range_bytes(r);
    auto table = image.file.chained_imports();
    auto starts = b.u32(4);
    auto nseg = b.u32(starts);
    if (nseg > image.file.segments.size())
        malformed("too many chained segments");
    b.check(uint64_t(starts) + 4, uint64_t(nseg) * 4);
    for (uint32_t i = 0; i < nseg; ++i) {
        auto offset = b.u32(uint64_t(starts) + 4 + i * 4);
        if (!offset)
            continue;
        uint64_t pos = uint64_t(starts) + offset;
        auto size = b.u32(pos);
        auto chain = b.sub(pos, size);
        chain.check(0, 22);
        auto page_size = chain.u16(4), pointer_format = chain.u16(6);
        auto segment_offset = chain.u64(8);
        auto pages = chain.u16(20);
        const bool arm64e = pointer_format == 1 || pointer_format == 9 || pointer_format == 12;
        if (!arm64e && pointer_format != 2 && pointer_format != 6)
            throw Error("chained_pointer", "unsupported chained pointer format " + std::to_string(pointer_format));
        if (page_size != 4096 && page_size != 16384)
            malformed("invalid chained page size");
        if (image.header + segment_offset != image.slide + image.file.segments[i].address)
            malformed("chained segment offset mismatch");
        chain.check(22, uint64_t(pages) * 2);
        const uint64_t strideBytes = arm64e ? 8 : 4;
        for (uint32_t page = 0; page < pages; ++page) {
            auto start = chain.u16(22 + page * 2);
            if (start == 0xffff)
                continue;
            if (start & 0x8000)
                throw Error("chained_multi", "multi-start chained pages unsupported");
            uint64_t at = start;
            while (true) {
                if (at + 8 > page_size)
                    malformed("chained pointer crosses page");
                auto p = image.location(i, uint64_t(page) * page_size + at);
                auto raw = readptr(p);
                uint64_t next = 0;
                uint64_t value = 0;
                if (arm64e) {
                    const bool auth = (raw >> 63) != 0;
                    const bool bind = (raw >> 62) & 1;
                    next = (raw >> 51) & 0x7ff;
                    if (bind) {
                        const uint64_t ordinalMask = (pointer_format == 12) ? 0xffffffull : 0xffffull;
                        const auto idx = raw & ordinalMask;
                        if (idx >= table.size())
                            malformed("chained arm64e import index out of bounds");
                        auto &imp = table[idx];
                        int64_t inlineAddend = 0;
                        if (!auth) {
                            inlineAddend = int64_t((raw >> 32) & 0x7ffffull);
                            if (inlineAddend & 0x40000) inlineAddend -= 0x80000;
                        }
                        const uint64_t addend = uint64_t(imp.addend) + uint64_t(inlineAddend);
                        auto ptr = resolve(image, imp.name, imp.ordinal, imp.weak, addend == 0);
                        value = ptr ? *ptr + addend : 0;
                    } else if (auth) {
                        const uint64_t target = raw & 0xffffffffull;
                        value = image.header + target;
                    } else {
                        const uint64_t target = raw & 0x7ffffffffffull;
                        const uint64_t high = (raw >> 43) & 0xffull;
                        value = (pointer_format == 1 ? (target + image.slide) : (image.header + target)) |
                                (high << 56);
                    }
                    if (auth && value && sign) {
                        const auto diversity = uint16_t(raw >> 32);
                        const uint64_t modifier = raw & (1ull << 48)
                                                        ? arm64e_blend_discriminator(uintptr_t(p), diversity)
                                                        : diversity;
                        value = sign(raw >> 49 & 3, value, modifier);
                    }
                } else {
                    next = (raw >> 51) & 0xfff;
                    if (raw >> 63) {
                        auto idx = raw & 0xffffff;
                        if (idx >= table.size())
                            malformed("chained import index out of bounds");
                        auto &imp = table[idx];
                        const uint64_t addend = uint64_t(imp.addend) + ((raw >> 24) & 255);
                        auto ptr = resolve(image, imp.name, imp.ordinal, imp.weak, addend == 0);
                        value = ptr ? *ptr + addend : 0;
                    } else {
                        auto target = raw & 0xfffffffffull;
                        auto high = (raw >> 36) & 255;
                        value = pointer_format == 2 ? ((high << 56) | target) + image.slide
                                                    : (image.header + target) | (high << 56);
                    }
                }
                writeptr(p, value);
                if (!next)
                    break;
                at += next * strideBytes;
            }
        }
    }
}
} // namespace mine
