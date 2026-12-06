// SPDX-License-Identifier: MIT
#pragma once
#include "macho.hpp"
#include "../../sdk/include/mine/unwind_abi.h"
#include <array>
#include <functional>
#include <memory>
#include <span>
#include <unordered_map>
#include <unordered_set>
#include <utility>

namespace mine {
namespace arm64 { class Cpu; }
struct Export {
    uint64_t value = 0, flags = 0, ordinal = 0;
    std::string import_name;
};
struct LazyBind {
    uintptr_t *slot;
    uintptr_t helper;
    std::string name;
    int ordinal;
    int64_t addend;
    bool weak;
};
struct Image;
struct DepRef {
    Image *image = nullptr;
    bool host = false;
};
struct Image {
    MachO file;
    void *mapping = nullptr;
    uint64_t mapping_size = 0, low = 0, slide = 0, header = 0;
    arm64::Cpu *translation = nullptr;
    void (*release_mapping)(Image &) noexcept = nullptr;
    std::vector<DepRef> deps;
    std::vector<fs::path> runpaths;
    std::unordered_map<std::string, Export> exports;
    std::unordered_map<uint64_t, LazyBind> lazy_binds;
    bool fixed = false, initialized = false, initializing = false;
    bool add_notified = false;
    bool has_objc = false, objc_mapped = false, objc_initialized = false;
    bool hidden_exports = false;
    bool nodelete = false, unloading = false;
    uint64_t tls_key = 0;
    explicit Image(const fs::path &path, uint32_t cpu = 0) : file(path, cpu) {}
    explicit Image(MachO &&parsed) : file(std::move(parsed)) {}
    ~Image();
    uint8_t *address(uint64_t vm, uint64_t size = 1) const;
    uint8_t *location(size_t segment, uint64_t offset, uint64_t size = 8) const;
    bool contains(uintptr_t address, size_t length = 1) const;
    bool contains_instructions(uintptr_t address) const;
    // The caller holds the owning loader's mutex.
    std::pair<const char *, uintptr_t> symbol_at_address(uintptr_t address) const;
    const dyld_unwind_sections &unwind_sections() const;

  private:
    struct AddressSymbol {
        uintptr_t address;
        const char *name;
    };
    struct AddressSection {
        uintptr_t start;
        uint64_t size;
        std::vector<AddressSymbol> symbols;
    };
    struct AddressIndex {
        struct CachedLookup {
            uintptr_t pc = 0;
            AddressSymbol symbol{};
            bool valid = false;
        };
        std::vector<AddressSymbol> exports;
        std::vector<AddressSection> sections;
        std::array<CachedLookup, 32> recent{};
    };
    AddressIndex index_symbols() const;
    mutable std::unique_ptr<AddressIndex> addressIndex;
    mutable std::optional<dyld_unwind_sections> unwindSections;
};

bool image_initializers(Image &, const std::function<bool(uintptr_t)> &);
bool image_terminators(Image &, const std::function<bool(uintptr_t)> &);
bool image_has_objc(const Image &);
Image *loaded_runpath_image(std::string_view name, std::span<const std::unique_ptr<Image>> images);
void configure_image_runpaths(Image &, const fs::path &executable, const std::vector<fs::path> &inherited);
fs::path locate_image_dependency(const std::string &, const Image &parent, const Image *main,
                                 const fs::path &runtime, const fs::path &executable, bool dynamic);
struct ImageTlsTemplate {
    uint64_t address = 0, size = 0;
    size_t alignment = 16;
    std::vector<uint64_t> initializers;
};
ImageTlsTemplate image_tls_template(const Image &);
void install_image_tlv(Image &, uint64_t templateSize, uintptr_t thunk);
using HostResolver = std::function<std::optional<uintptr_t>(const std::string &)>;
std::optional<uintptr_t> image_export(Image &, const std::string &, std::unordered_set<Image *> &,
                                     const HostResolver &);
std::optional<uintptr_t> search_image_dependencies(Image &, const std::string &,
                                                   const HostResolver &, bool searchSelf);
using ImportResolver = std::function<std::optional<uintptr_t>(Image &, const std::string &, int, bool, bool)>;
using PointerSigner = std::function<uintptr_t(unsigned, uintptr_t, uint64_t)>;
void read_image_exports(Image &);
void rebase_image(Image &);
void bind_image(Image &, Range, bool lazy, bool weak, bool defer, const ImportResolver &);
void fixup_chained_image(Image &, const ImportResolver &, const PointerSigner &);
} // namespace mine
