// SPDX-License-Identifier: MIT
#include "image.hpp"
#include <algorithm>
#include <cstring>
#include <set>

namespace mine {
Image::~Image() {
    if (mapping && release_mapping) release_mapping(*this);
}
uint8_t *Image::address(uint64_t vm, uint64_t size) const {
    for (auto &s : file.segments)
        if (s.name != "__PAGEZERO" && vm >= s.address && vm - s.address <= s.size &&
            size <= s.size - (vm - s.address))
            return reinterpret_cast<uint8_t *>(slide + vm);
    malformed("virtual address outside image: " + file.path.string());
}
uint8_t *Image::location(size_t seg, uint64_t off, uint64_t size) const {
    if (seg >= file.segments.size())
        malformed("invalid fixup segment");
    const auto &s = file.segments[seg];
    if (off > s.size || size > s.size - off || s.name == "__PAGEZERO")
        malformed("fixup exceeds segment");
    return address(s.address + off, size);
}
std::optional<uintptr_t> image_export(Image &image, const std::string &name,
                                      std::unordered_set<Image *> &seen, const HostResolver &host) {
    if (!seen.insert(&image).second)
        return std::nullopt;
    auto it = image.exports.find(name);
    if (it != image.exports.end()) {
        auto &e = it->second;
        if (e.flags & 8) {
            if (!e.ordinal || e.ordinal > image.deps.size())
                malformed("invalid re-export ordinal");
            auto &d = image.deps[e.ordinal - 1];
            const auto &sym = e.import_name.empty() ? name : e.import_name;
            return d.host    ? host(sym)
                   : d.image ? image_export(*d.image, sym, seen, host)
                             : std::nullopt;
        }
        if (e.flags & 16)
            throw Error("symbol_resolver", "stub-and-resolver export unsupported: " + name);
        return e.value;
    }
    for (size_t i = 0; i < image.deps.size(); ++i)
        if (image.file.dependencies[i].reexport) {
            auto &d = image.deps[i];
            auto p = d.host    ? host(name)
                     : d.image ? image_export(*d.image, name, seen, host)
                               : std::nullopt;
            if (p)
                return p;
        }
    return std::nullopt;
}
bool Image::contains(uintptr_t address, size_t length) const {
    for (const auto &segment : file.segments) {
        auto start = slide + segment.address;
        if (segment.name != "__PAGEZERO" && address >= start && address - start < segment.size &&
            length <= segment.size - (address - start))
            return true;
    }
    return false;
}
std::optional<uintptr_t> search_image_dependencies(Image &image, const std::string &name,
                                                   const HostResolver &host, bool searchSelf) {
    std::unordered_set<Image *> searched;
    auto search = [&](auto &&recurse, Image &current, bool includeCurrent) -> std::optional<uintptr_t> {
        if (!searched.insert(&current).second) return std::nullopt;
        if (includeCurrent) {
            std::unordered_set<Image *> seen;
            if (auto result = image_export(current, name, seen, host)) return result;
        }
        for (const auto &dependency : current.deps) {
            auto result = dependency.host    ? host(name)
                          : dependency.image ? recurse(recurse, *dependency.image, true)
                                             : std::nullopt;
            if (result) return result;
        }
        return std::nullopt;
    };
    return search(search, image, searchSelf);
}
bool Image::contains_instructions(uintptr_t address) const {
    // Read-only data can also live in an executable __TEXT segment.
    constexpr uint32_t instructionFlags = 0x80000400; // S_ATTR_PURE_INSTRUCTIONS | S_ATTR_SOME_INSTRUCTIONS
    for (const auto &segment : file.segments) {
        const uintptr_t start = slide + segment.address;
        if (!(segment.prot & 4) || address < start || address - start >= segment.size)
            continue;
        for (const auto &section : segment.sections) {
            const uintptr_t sectionStart = slide + section.address;
            if (address >= sectionStart && address - sectionStart < section.size &&
                ((section.flags & instructionFlags) || (section.flags & 255) == 8)) // S_SYMBOL_STUBS
                return true;
        }
    }
    return false;
}
Image::AddressIndex Image::index_symbols() const {
    AddressIndex index;
    index.exports.reserve(exports.size());
    for (const auto &[export_name, symbol] : exports)
        if (!(symbol.flags & 0x1b)) // Skip TLV, absolute, reexport and resolver entries.
            index.exports.push_back({symbol.value, export_name.c_str() + export_name.starts_with('_')});
    for (const auto &segment : file.segments)
        for (const auto &section : segment.sections)
            index.sections.push_back({slide + section.address, section.size, {}});
    for (const auto &symbol : file.symbols) {
        if ((symbol.type & 0xe0) || (symbol.type & 0x0e) != 0x0e || !symbol.section ||
            symbol.section > index.sections.size() || symbol.name.empty())
            continue;
        auto target = slide + symbol.value;
        auto &section = index.sections[symbol.section - 1];
        if (target >= section.start && target - section.start < section.size)
            section.symbols.push_back({target, symbol.name.c_str() + symbol.name.starts_with('_')});
    }
    // Keep iteration order among aliases so the last same-address name wins.
    auto order = [](auto &symbols) {
        std::stable_sort(symbols.begin(), symbols.end(), [](const auto &left, const auto &right) {
            return left.address < right.address;
        });
    };
    order(index.exports);
    for (auto &section : index.sections)
        order(section.symbols);
    return index;
}
std::pair<const char *, uintptr_t> Image::symbol_at_address(uintptr_t address) const {
    if (!addressIndex) {
        try {
            addressIndex = std::make_unique<AddressIndex>(index_symbols());
        } catch (const std::bad_alloc &) {
            return {};
        }
    }
    // Repeated stack walks resolve the same return PCs in immutable image tables.
    auto &cached = addressIndex->recent[((address >> 2) ^ (address >> 9)) % addressIndex->recent.size()];
    if (cached.valid && cached.pc == address)
        return {cached.symbol.name, cached.symbol.address};
    auto predecessor = [address](const std::vector<AddressSymbol> &symbols) -> AddressSymbol {
        auto upper = std::upper_bound(symbols.begin(), symbols.end(), address,
            [](uintptr_t value, const AddressSymbol &symbol) { return value < symbol.address; });
        return upper == symbols.begin() ? AddressSymbol{0, nullptr} : *std::prev(upper);
    };
    auto winner = predecessor(addressIndex->exports);
    // Only local symbols in the containing section may override an export.
    for (auto item = addressIndex->sections.rbegin(); item != addressIndex->sections.rend(); ++item) {
        if (address < item->start || address - item->start >= item->size)
            continue;
        const auto local = predecessor(item->symbols);
        if (local.name && local.address >= winner.address)
            winner = local;
        break;
    }
    cached = {address, winner, true};
    return {winner.name, winner.address};
}
bool image_initializers(Image &image, const std::function<bool(uintptr_t)> &initialize) {
    for (const auto &segment : image.file.segments)
        for (const auto &section : segment.sections) {
            const unsigned type = section.flags & 255;
            if (type != 9 && type != 22) continue;
            const bool offsets = type == 22;
            const unsigned stride = offsets ? 4 : 8;
            if (section.size % stride) malformed("initializer section size");
            for (uint64_t index = 0; index < section.size; index += stride) {
                uintptr_t pointer = 0;
                std::memcpy(&pointer, image.address(section.address + index, stride), stride);
                if (offsets && pointer > UINTPTR_MAX - image.header)
                    malformed("initializer offset overflow");
                if (offsets) pointer += image.header;
                if (!pointer || (offsets && !image.contains(pointer)))
                    malformed("invalid initializer address");
                if (!initialize(pointer)) return false;
            }
        }
    return true;
}

bool image_has_objc(const Image &image) {
    for (const auto &segment : image.file.segments)
        for (const auto &section : segment.sections)
            if (section.name == "__objc_imageinfo" && section.size >= 8 &&
                (segment.name == "__DATA" || segment.name == "__DATA_CONST" ||
                 segment.name == "__DATA_DIRTY"))
                return true;
    return false;
}

bool image_terminators(Image &image, const std::function<bool(uintptr_t)> &terminate) {
    // __mod_term_func lists (S_MOD_TERM_FUNC_POINTERS) run in reverse order of
    // the initializers, matching dyld's teardown of the same section type.
    for (auto seg = image.file.segments.rbegin(); seg != image.file.segments.rend(); ++seg)
        for (auto s = seg->sections.rbegin(); s != seg->sections.rend(); ++s)
            if ((s->flags & 255) == 10) {
                if (s->size % 8)
                    malformed("terminator section size");
                for (int64_t at = int64_t(s->size) - 8; at >= 0; at -= 8) {
                    uintptr_t ptr = 0;
                    std::memcpy(&ptr, image.address(s->address + uint64_t(at), 8), 8);
                    if (!ptr || !image.contains(ptr))
                        malformed("invalid terminator address");
                    if (!terminate(ptr)) return false;
                }
            }
    return true;
}

ImageTlsTemplate image_tls_template(const Image &image) {
    ImageTlsTemplate result;
    uint64_t low = UINT64_MAX, high = 0;
    for (const auto &segment : image.file.segments)
        for (const auto &section : segment.sections) {
            const unsigned type = section.flags & 0xff;
            if (type == 0x11 || type == 0x12) {
                low = std::min(low, section.address);
                high = std::max(high, section.address + section.size);
                result.alignment = std::max(result.alignment, size_t(1) << section.align);
            }
            if (type == 0x15) {
                if (section.size % 8) malformed("invalid TLS initializer function section");
                for (uint64_t off = 0; off < section.size; off += 8) {
                    uint64_t function;
                    std::memcpy(&function, image.address(section.address + off, 8), 8);
                    if (function) result.initializers.push_back(function);
                }
            }
        }
    if (high > low) {
        result.address = low;
        result.size = high - low;
    }
    return result;
}

void install_image_tlv(Image &image, uint64_t templateSize, uintptr_t thunk) {
    for (const auto &segment : image.file.segments)
        for (const auto &section : segment.sections) {
            if ((section.flags & 0xff) != 0x13) continue;
            if (section.size % 24 || !image.tls_key) malformed("invalid TLV descriptor section");
            for (uint64_t off = 0; off < section.size; off += 24) {
                auto *descriptor = image.address(section.address + off, 24);
                uint64_t offset;
                std::memcpy(&offset, descriptor + 16, 8);
                if (offset >= templateSize) malformed("TLV offset exceeds template");
                std::memcpy(descriptor, &thunk, 8);
                std::memcpy(descriptor + 8, &image.tls_key, 8);
            }
        }
}

const dyld_unwind_sections &Image::unwind_sections() const {
    if (unwindSections) return *unwindSections;
    // Section ranges stay fixed for the entire lifetime of this mapped image.
    dyld_unwind_sections info{};
    info.mh = reinterpret_cast<void *>(header);
    for (const auto &segment : file.segments)
        for (const auto &section : segment.sections) {
            if (!section.size)
                continue;
            if (section.name == "__eh_frame") {
                info.dwarf_section = address(section.address, section.size);
                info.dwarf_section_length = section.size;
            } else if (section.name == "__unwind_info") {
                info.compact_unwind_section = address(section.address, section.size);
                info.compact_unwind_section_length = section.size;
            }
        }
    return unwindSections.emplace(info);
}

namespace {
bool path_within(const fs::path &path, const fs::path &root) {
    const auto relative = path.lexically_relative(root);
    return !relative.empty() && relative.begin()->native() != "..";
}

fs::path runtime_library_alias(const fs::path &candidate, const fs::path &runtime) {
    const auto path = candidate.lexically_normal();
    const auto usr = runtime / "usr/lib";
    std::error_code error;
    if (path == usr / "libSystem.dylib" && fs::is_regular_file(usr / "libSystem.B.dylib", error))
        return usr / "libSystem.B.dylib";

    const auto framework = path.parent_path();
    if (framework.parent_path() != runtime / "System/Library/Frameworks" ||
        framework.extension() != ".framework" || framework.stem() != path.filename())
        return candidate;
    if (fs::is_symlink(path, error))
        return candidate; // The loader already resolves real symlinks.

    const auto versions = framework / "Versions";
    const auto current = versions / "Current" / path.filename();
    if (fs::is_regular_file(current, error)) return current;

    // Some hosts install the ARM64 ZIP as ordinary files. A framework with
    // one version still has a single dylib identity across both entry paths.
    fs::path versioned;
    for (fs::directory_iterator entry(versions, error), end; entry != end && !error; entry.increment(error)) {
        const auto version = entry->path() / path.filename();
        std::error_code status;
        if (!fs::is_regular_file(version, status)) continue;
        if (!versioned.empty()) return candidate;
        versioned = version;
    }
    return !error && !versioned.empty() ? versioned : candidate;
}

fs::path nested_bundle_framework(const std::string &name, const fs::path &executable,
                                 const Image &parent, const Image *main) {
    const fs::path suffix(name.substr(7));
    if (suffix.empty()) return {};
    const auto framework = *suffix.begin();
    if (suffix.is_absolute() || framework.extension() != ".framework" ||
        framework.stem() != suffix.filename() ||
        std::any_of(suffix.begin(), suffix.end(), [](const fs::path &part) {
            return part == "." || part == "..";
        }))
        return {};

    // Search this bundle's private framework directories and require an
    // unambiguous LC_ID_DYLIB. The declared runpaths have already been tried.
    std::error_code error;
    const auto physical = fs::canonical(executable, error);
    if (error) return {};
    fs::path bundle;
    for (auto directory = physical.parent_path(); directory.has_relative_path(); directory = directory.parent_path())
        if (directory.extension() == ".app") bundle = directory;
    if (bundle.empty()) return {};

    std::set<fs::path> seen;
    std::vector<fs::path> pending;
    auto append = [&](const fs::path &directory) {
        std::error_code ec;
        auto canonical = fs::canonical(directory, ec);
        if (!ec && canonical.filename() == "Frameworks" && path_within(canonical, bundle) &&
            fs::is_directory(canonical, ec) && seen.insert(canonical).second)
            pending.push_back(std::move(canonical));
    };
    for (const auto &directory : parent.runpaths) append(directory);
    if (main && main != &parent)
        for (const auto &directory : main->runpaths) append(directory);
    append(bundle / "Contents" / "Frameworks");
    fs::path match;
    for (size_t i = 0; i < pending.size(); ++i) {
        const auto directory = pending[i];
        auto candidate = fs::canonical(directory / suffix, error);
        if (!error && path_within(candidate, directory) && fs::is_regular_file(candidate, error) &&
            candidate != match) {
            try {
                const MachO library(candidate, parent.file.cpu);
                if (library.filetype == 6 && library.install_name == name) {
                    if (!match.empty()) return {};
                    match = std::move(candidate);
                }
            } catch (const Error &) {
                // A private framework with a different slice is not a candidate.
            }
        }
        for (fs::directory_iterator child(directory, fs::directory_options::skip_permission_denied, error), end;
             child != end && !error; child.increment(error)) {
            if (child->path().extension() != ".framework") continue;
            append(child->path() / "Frameworks");
            const auto versions = child->path() / "Versions";
            std::error_code versionError;
            for (fs::directory_iterator version(versions, fs::directory_options::skip_permission_denied, versionError);
                 version != end && !versionError; version.increment(versionError))
                append(version->path() / "Frameworks");
        }
    }
    return match;
}
} // namespace

Image *loaded_runpath_image(std::string_view name, std::span<const std::unique_ptr<Image>> images) {
    if (!name.starts_with("@rpath/")) return nullptr;
    Image *match = nullptr;
    for (const auto &image : images) {
        if (image->unloading || image->file.install_name != name) continue;
        if (match) return nullptr;
        match = image.get();
    }
    return match;
}

fs::path locate_image_dependency(const std::string &name, const Image &parent,
                                 const Image *main, const fs::path &runtime,
                                 const fs::path &executable, bool dynamic) {
    // Apps commonly ship libswiftCore / overlay dylibs next to the executable.
    // Mine's Foundation overlay and /usr/lib/swift already provide that ABI.
    // Loading both copies registers duplicate SwiftObject classes and aborts.
    auto runtimeSwift = [&](std::string_view leaf) -> fs::path {
        if (leaf.size() < 12 || !leaf.starts_with("libswift") || !leaf.ends_with(".dylib"))
            return {};
        auto candidate = runtime / "usr/lib/swift" / std::string(leaf);
        return fs::is_regular_file(candidate) ? candidate : fs::path{};
    };
    auto expand = [&](const std::string &value) -> fs::path {
        if (value.starts_with("@loader_path/"))
            return parent.file.path.parent_path() / value.substr(13);
        if (value.starts_with("@executable_path/"))
            return executable.parent_path() / value.substr(17);
        if (value.starts_with("/usr/lib/") || value.starts_with("/System/Library/"))
            return runtime / value.substr(1);
        if (!value.empty() && value[0] == '@')
            throw Error("library_path", "unsupported install-name token: " + value);
        fs::path p = value;
        return p.is_absolute() ? p : parent.file.path.parent_path() / p;
    };
    bool relativeOpen = dynamic && !name.empty() && name.front() != '/' && name.front() != '@';
    if (name.starts_with("@rpath/") || relativeOpen) {
        const auto suffix = relativeOpen ? name : name.substr(7);
        if (auto swift = runtimeSwift(suffix); !swift.empty())
            return swift;
        for (const auto &r : parent.runpaths) {
            auto p = r / suffix;
            if (fs::is_regular_file(p))
                return p;
        }
        // dyld also resolves dependent @rpath entries against the main
        // executable's LC_RPATH list; bundle plugins rely on that fallback.
        if (main && &parent != main) {
            for (const auto &r : main->runpaths) {
                auto p = r / suffix;
                if (fs::is_regular_file(p))
                    return p;
            }
        }
        if (!relativeOpen) {
            if (suffix.size())
                if (auto candidate = nested_bundle_framework(name, executable, parent, main); !candidate.empty())
                    return candidate;
            throw Error("missing_library", "cannot resolve " + name + " from " + parent.file.path.string());
        }
        if (name.find('/') == std::string::npos) {
            auto fallback = runtime_library_alias(runtime / "usr/lib" / name, runtime);
            if (fs::is_regular_file(fallback)) return fallback;
        }
    }
    auto path = runtime_library_alias(expand(name), runtime);
    if (auto swift = runtimeSwift(path.filename().string()); !swift.empty())
        return swift;
    if (!fs::is_regular_file(path))
        throw Error("missing_library", "cannot resolve " + name + " from " +
                                           parent.file.path.string() + " (looked in " +
                                           path.string() + ")");
    return path;
}

void configure_image_runpaths(Image &image, const fs::path &executable,
                              const std::vector<fs::path> &inherited) {
    // Unusable LC_RPATH entries contribute no directory to the search.
    for (const auto &r : image.file.rpaths) {
        if (r.starts_with("@loader_path/"))
            image.runpaths.push_back(image.file.path.parent_path() / r.substr(13));
        else if (r == "@loader_path")
            image.runpaths.push_back(image.file.path.parent_path());
        else if (r.starts_with("@executable_path/"))
            image.runpaths.push_back(executable.parent_path() / r.substr(17));
        else if (r == "@executable_path")
            image.runpaths.push_back(executable.parent_path());
        else if (!r.empty() && r[0] == '/')
            image.runpaths.push_back(r);
    }
    image.runpaths.insert(image.runpaths.end(), inherited.begin(), inherited.end());
}

} // namespace mine
