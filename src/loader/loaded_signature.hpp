// SPDX-License-Identifier: MIT
#pragma once
#include "../frameworks/Security/CodeSignature.h"
#include "../../sdk/include/mine/loaded_signature.h"
#include <cstring>

namespace mine {
struct Image;
using LoadedSignatureVerifier = int32_t (*)(const Image &, CodeBytes, uint32_t,
                                           const CodeSignature &);

inline int32_t copyLoadedSignature(const Image *image, CodeBytes slice, uint32_t validate,
                                   void *output, size_t capacity, mine_loaded_signature *result,
                                   LoadedSignatureVerifier verify) {
    if (!result) return -50;
    *result = {};
    if (validate > 1 || (!output && capacity)) return -50;
    if (!image) return CodeSignatureNoSuchCode;
    CodeBytes blob{};
    uint32_t signatureOffset = 0;
    int32_t status = codeFindSignature(slice, &signatureOffset, &blob);
    if (status) return status;
    CodeSignature signature{};
    status = codeReadSignature(blob, &signature);
    if (status) return status;
    blob.n = codeBig32(blob.p + 4);
    if (output && capacity < blob.n) return -50;
    if (validate) {
        if (!verify) return CodeSignatureUnsupported;
        status = verify(*image, slice, signatureOffset, signature);
        if (status) return status;
    }
    if (output) std::memcpy(output, blob.p, blob.n);
    result->length = blob.n;
    return 0;
}
} // namespace mine
