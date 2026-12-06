// SPDX-License-Identifier: MIT
#pragma once
#include "common.hpp"
#include <optional>
#include <span>
#include <string_view>
#include <vector>

namespace mine {
inline constexpr uint32_t cpu_x86_64 = 0x01000007;
inline constexpr uint32_t cpu_arm64 = 0x0100000c;
inline constexpr bool arm64e_subtype(uint32_t subtype) { return (subtype & 0x00ffffff) == 2; }
inline constexpr uint64_t arm64e_blend_discriminator(uint64_t address, uint16_t diversity) {
    return (address & 0x0000ffffffffffffull) | (uint64_t(diversity) << 48);
}
inline bool macho_file_magic(uint32_t value) {
    switch (value) {
    case 0xfeedfacf: case 0xfeedface: case 0xcffaedfe: case 0xcefaedfe:
    case 0xcafebabe: case 0xcafebabf: case 0xbebafeca: case 0xbfbafeca:
        return true;
    default:
        return false;
    }
}

struct Bytes {
    std::span<const uint8_t> data;
    void check(uint64_t off, uint64_t n) const;
    uint8_t u8(uint64_t off) const;
    uint16_t u16(uint64_t off) const;
    uint32_t u32(uint64_t off) const;
    uint64_t u64(uint64_t off) const;
    uint32_t be32(uint64_t off) const;
    uint64_t be64(uint64_t off) const;
    std::string_view str_view(uint64_t off, uint64_t end) const;
    std::string str(uint64_t off, uint64_t end) const;
    std::string name(uint64_t off) const;
    Bytes sub(uint64_t off, uint64_t n) const;
};
struct Range {
    uint32_t offset = 0, size = 0;
};
struct Section {
    std::string segment, name;
    uint64_t address, size;
    uint32_t offset, align, flags, reserved1, reserved2;
};
struct Segment {
    std::string name;
    uint64_t address, size, offset, file_size;
    uint32_t maxprot, prot;
    std::vector<Section> sections;
};
struct Dependency {
    std::string name;
    bool weak, reexport, upward;
};
struct Symbol {
    std::string name;
    uint8_t type, section;
    uint16_t desc;
    uint64_t value;
};
struct MachOImport {
    std::string name;
    int ordinal;
    bool weak;
    int64_t addend;
};
struct LoadCommand {
    uint32_t type, size;
    uint64_t offset;
};
struct UnixThreadEntry {
    std::optional<uint64_t> pc; // Preferred virtual address, unlike LC_MAIN's file offset.
    bool default_state = true;
};
struct MachO {
    fs::path path;
    std::vector<uint8_t> storage;
    // Original file offset of storage[0], including when only fixup data remains.
    uint64_t storage_offset = 0;
    uint64_t slice_offset = 0, slice_size = 0;
    uint32_t cpu = 0, subtype = 0, filetype = 0, flags = 0, minimum_os = 0, sdk = 0, platform = 0;
    uint32_t selected_cpu = 0; // Universal record selection, before reading the slice header.
    std::vector<uint32_t> architectures;
    std::vector<Segment> segments;
    std::vector<LoadCommand> commands;
    std::vector<Dependency> dependencies;
    std::vector<std::string> rpaths;
    std::vector<Symbol> symbols;
    std::optional<uint64_t> entry;
    std::optional<UnixThreadEntry> unixthread;
    std::string install_name;
    Range rebase, bind, weak_bind, lazy_bind, exports, chained;
    bool encrypted = false;
    bool legacy_relocations = false;
    explicit MachO(const fs::path &file, uint32_t requested_cpu = 0);
    Bytes bytes() const {
        return Bytes{storage}.sub(slice_offset - storage_offset, slice_size);
    }
    Bytes range_bytes(Range range) const;
    std::vector<MachOImport> chained_imports() const;
    std::vector<MachOImport> legacy_imports() const;
    std::optional<uint64_t> import_stub(std::string_view symbol) const;
    void retain_fixup_bytes();
    std::string inspect() const;
    static std::string architecture(uint32_t cpu);
};
} // namespace mine
