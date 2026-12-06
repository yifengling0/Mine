// SPDX-License-Identifier: MIT
#pragma once
#include "common.hpp"
#include <span>
#include <string_view>
#include <fstream>
#include <vector>

namespace mine {
// Read a top-level string from the binary bundle launch metadata.
inline std::string binary_bundle_string(const std::string &file, std::string_view key) {
    auto fail = []() -> void {
        throw Error("bundle_metadata", "malformed binary Info.plist", "input");
    };
    const auto *data = reinterpret_cast<const unsigned char *>(file.data());
    auto check = [&](uint64_t p, uint64_t n) {
        if (p > file.size() || n > file.size() - p)
            fail();
    };
    auto integer = [&](uint64_t p, unsigned n) {
        if (!n || n > 8)
            fail();
        check(p, n);
        uint64_t v = 0;
        for (unsigned i = 0; i < n; ++i)
            v = (v << 8) | data[p + i];
        return v;
    };
    if (file.size() < 40 || !file.starts_with("bplist00"))
        fail();
    auto trailer = file.size() - 32;
    auto offsets = integer(trailer + 6, 1), refs = integer(trailer + 7, 1);
    auto count = integer(trailer + 8, 8), top = integer(trailer + 16, 8),
         table = integer(trailer + 24, 8);
    if (!offsets || offsets > 8 || !refs || refs > 8 || !count || top >= count || table < 8 ||
        table > trailer || count > (trailer - table) / offsets)
        fail();
    auto position = [&](uint64_t object) {
        if (object >= count)
            fail();
        auto p = integer(table + object * offsets, unsigned(offsets));
        if (p < 8 || p >= table)
            fail();
        return p;
    };
    auto length = [&](uint64_t &p) {
        uint64_t n = data[p++] & 15;
        if (n == 15) {
            if (p >= table || (data[p] >> 4) != 1 || (data[p] & 15) > 3)
                fail();
            unsigned bytes = 1u << (data[p++] & 15);
            n = integer(p, bytes);
            p += bytes;
        }
        return n;
    };
    auto string = [&](uint64_t object) {
        auto p = position(object);
        auto kind = data[p] >> 4;
        auto n = length(p);
        unsigned width = kind == 5 ? 1 : kind == 6 ? 2 : 0;
        if (!width || p > table || n > (table - p) / width)
            fail();
        std::string value;
        for (uint64_t i = 0; i < n; ++i) {
            auto c = integer(p + i * width, width);
            if (!c || (c >= 0xd800 && c <= 0xdfff))
                fail();
            if (c < 0x80)
                value += char(c);
            else if (c < 0x800) {
                value += char(0xc0 | (c >> 6));
                value += char(0x80 | (c & 63));
            } else {
                value += char(0xe0 | (c >> 12));
                value += char(0x80 | ((c >> 6) & 63));
                value += char(0x80 | (c & 63));
            }
        }
        return value;
    };
    auto p = position(top);
    if ((data[p] >> 4) != 13)
        fail();
    auto n = length(p);
    if (p > table || n > (table - p) / (2 * refs))
        fail();
    for (uint64_t i = 0; i < n; ++i) {
        if (string(integer(p + i * refs, unsigned(refs))) == key)
            return string(integer(p + (n + i) * refs, unsigned(refs)));
    }
    return {};
}
// Shared by the CLI and platform registrations, including binary metadata.
inline fs::path application(const fs::path &input, std::string *minimum_os = nullptr,
                            std::string *display_name = nullptr, std::string *identifier = nullptr,
                            std::string *icon = nullptr) {
    if (!fs::is_directory(input))
        return input;
    auto plist = input / "Contents/Info.plist";
    std::ifstream stream(plist);
    if (!stream)
        throw Error("bundle_metadata", "missing Contents/Info.plist", "input");
    std::string text((std::istreambuf_iterator<char>(stream)), {});
    auto field = [&](const std::string &key) -> std::string {
        if (text.starts_with("bplist")) return binary_bundle_string(text,key);
        std::string tag = "<key>" + key + "</key>";
        auto pos = text.find(tag);
        if (pos == text.npos) return {};
        pos = text.find_first_not_of(" \t\r\n",pos+tag.size());
        if (pos == text.npos || text.compare(pos,8,"<string>") != 0) return {};
        auto end = text.find("</string>",pos+8);
        return end == text.npos ? std::string{} : text.substr(pos+8,end-pos-8);
    };
    std::string name = field("CFBundleExecutable");
    if (minimum_os) *minimum_os = field("LSMinimumSystemVersion");
    if (display_name) {
        *display_name = field("CFBundleDisplayName");
        if (display_name->empty()) *display_name = field("CFBundleName");
    }
    if (identifier) *identifier = field("CFBundleIdentifier");
    if (icon) {
        *icon = field("CFBundleIconFile");
        if (icon->empty()) *icon = field("CFBundleIconName");
    }
    if (name.empty() || name == "." || name == ".." || name.find_first_of("/\\") != name.npos ||
        name.find('&') != name.npos)
        throw Error("bundle_metadata", "unsupported executable name", "input");
    auto base = fs::canonical(input / "Contents/MacOS");
    auto result = fs::canonical(base / name);
    if (result.parent_path() != base)
        throw Error("bundle_metadata", "executable escapes bundle directory", "input");
    return result;
}
} // namespace mine
