// SPDX-License-Identifier: MIT
#include "loader.hpp"
#include "loaded_signature.hpp"
#include "../bridge/vm.hpp"
#include <openssl/evp.h>

namespace mine {
namespace {
size_t codeDigest(uint8_t type, const uint8_t *bytes, size_t length, uint8_t *output) {
    const char *name;
    switch (type) {
    case 1: name = "SHA1"; break;
    case 2: case 3: name = "SHA256"; break;
    case 4: name = "SHA384"; break;
    case 5: name = "SHA512"; break;
    default: return 0;
    }
    size_t size = 0;
    if (!EVP_Q_digest(nullptr, name, nullptr, bytes, length, output, &size)) return 0;
    return type == 3 ? 20 : size;
}

int32_t verifyLoadedImage(const Image &image, CodeBytes slice, uint32_t signedLength,
                          const CodeSignature &signature) {
    if (!image.fixed || image.file.legacy_relocations) return CodeSignatureUnsupported;
    const int32_t status = codeCheckPages(slice, signedLength, &signature, codeDigest);
    if (status) return status;
    bool executable = false;
    for (const auto &segment : image.file.segments) {
        if (!(segment.prot & VM_PROT_EXECUTE) || !segment.size) continue;
        if (!segment.file_size || segment.offset > signedLength ||
            segment.file_size > signedLength - segment.offset)
            return CodeSignatureFailed;
        const auto bytes = image.file.bytes().data.subspan(segment.offset, segment.file_size);
        if (!guest_executable_matches(image.slide + segment.address, segment.size, bytes))
            return CodeSignatureFailed;
        executable = true;
    }
    return executable ? 0 : CodeSignatureBadFormat;
}
} // namespace

extern "C" int32_t mine_host_loaded_signature(uint32_t validate, void *output, size_t capacity,
                                                mine_loaded_signature *result) {
    if (!active_loader)
        return copyLoadedSignature(nullptr, {}, validate, output, capacity, result, verifyLoadedImage);
    std::lock_guard lock(active_loader->mutex);
    const auto *image = active_loader->images.empty() ? nullptr : active_loader->images.front().get();
    const auto bytes = image ? image->file.bytes().data : std::span<const uint8_t>{};
    return copyLoadedSignature(image, {bytes.data(), bytes.size()}, validate, output,
                               capacity, result, verifyLoadedImage);
}
} // namespace mine
