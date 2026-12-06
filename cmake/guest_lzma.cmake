# SPDX-License-Identifier: MIT
include_guard(GLOBAL)

function(mine_guest_lzma arch runtime clang libsystem)
  set(image "${runtime}/usr/lib/liblzma.5.dylib")
  add_custom_command(OUTPUT "${image}"
    BYPRODUCTS "${runtime}/usr/lib/liblzma.dylib"
    COMMAND "${Python3_EXECUTABLE}" "${CMAKE_SOURCE_DIR}/tools/build_guest_lzma.py"
      --root "${CMAKE_SOURCE_DIR}" --build "${CMAKE_BINARY_DIR}/liblzma-guest-${arch}"
      --runtime "${runtime}" --clang "${clang}" --arch "${arch}"
      --linker "${MINE_GUEST_LD}" --archiver "${MINE_GUEST_AR}"
    DEPENDS "${libsystem}"
      "${CMAKE_SOURCE_DIR}/tools/build_guest_lzma.py"
      "${CMAKE_SOURCE_DIR}/tools/fetch_sources.py"
      "${CMAKE_SOURCE_DIR}/tools/guest_versions.py"
      "${CMAKE_SOURCE_DIR}/third_party/sources.lock.json"
      "${CMAKE_SOURCE_DIR}/third_party/recipes/liblzma-ohos.json"
      "${CMAKE_SOURCE_DIR}/third_party/licenses/liblzma.txt"
    VERBATIM)
  set(MINE_GUEST_LZMA "${image}" PARENT_SCOPE)
endfunction()
