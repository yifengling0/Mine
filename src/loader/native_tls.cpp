// SPDX-License-Identifier: MIT
#include "native_tls.hpp"
#include <cstdlib>
#include <cstring>
#include <memory>
#include <mutex>
#include <unordered_map>
#include <unistd.h>

namespace mine {
struct TlsTemplate {
    std::vector<uint8_t> bytes;
    size_t alignment;
    std::vector<uintptr_t> initializers;
};
struct TlsBlock {
    std::unique_ptr<uint8_t, decltype(&std::free)> data{nullptr, &std::free};
    size_t size;
};
static std::mutex tls_mutex;
static std::unordered_map<uint64_t, TlsTemplate> tls_templates;
static uint64_t next_tls_key = 1;
thread_local std::unordered_map<uint64_t, TlsBlock> tls_blocks;
void clear_thread_tls() {
    tls_blocks.clear();
}
uint64_t register_tls(const uint8_t *bytes, uint64_t size, size_t alignment,
                      std::vector<uintptr_t> initializers) {
    TlsTemplate source{{bytes, bytes + size}, alignment, std::move(initializers)};
    std::lock_guard lock(tls_mutex);
    const auto key = next_tls_key++;
    tls_templates.emplace(key, std::move(source));
    return key;
}
void unregister_tls(uint64_t key) {
    tls_blocks.erase(key);
    std::lock_guard lock(tls_mutex);
    tls_templates.erase(key);
}
static void *tls_address(uint64_t key, uint64_t offset) {
    auto it = tls_blocks.find(key);
    if (it == tls_blocks.end()) {
        std::vector<uintptr_t> initializers;
        {
            std::lock_guard lock(tls_mutex);
            auto found = tls_templates.find(key);
            if (found == tls_templates.end())
                ::_exit(125);
            const auto &source = found->second;
            void *memory = nullptr;
            if (posix_memalign(&memory, source.alignment, source.bytes.size()))
                ::_exit(125);
            TlsBlock block{{static_cast<uint8_t *>(memory), &std::free}, source.bytes.size()};
            std::memcpy(memory, source.bytes.data(), block.size);
            it = tls_blocks.emplace(key, std::move(block)).first;
            initializers = source.initializers;
        }
        // Run Mach-O S_THREAD_LOCAL_INIT_FUNCTION_POINTERS after inserting the
        // thread's TLS block so initializers can resolve their own TLV slots
        // without re-entering initialization.
        for (uintptr_t fn : initializers) {
            if (fn) reinterpret_cast<void (*)()>(fn)();
        }
        it = tls_blocks.find(key);
        if (it == tls_blocks.end())
            ::_exit(125);
    }
    if (offset >= it->second.size)
        ::_exit(125);
    return it->second.data.get() + offset;
}
extern "C" void *mine_tlv_resolve(uint64_t *descriptor) {
    try {
        return tls_address(descriptor[1], descriptor[2]);
    } catch (...) {
        ::_exit(125);
    }
}
} // namespace mine
