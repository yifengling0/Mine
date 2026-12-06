// SPDX-License-Identifier: MIT
#pragma once

namespace mine {
int darwin_errno(int nativeError);
extern thread_local int guest_errno;
} // namespace mine
