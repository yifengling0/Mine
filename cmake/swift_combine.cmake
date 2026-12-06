# SPDX-License-Identifier: MIT
if(MINE_BUILD_SWIFT_COMBINE AND NOT MINE_BUILD_SWIFT_RUNTIME)
  message(FATAL_ERROR "MINE_BUILD_SWIFT_COMBINE requires MINE_BUILD_SWIFT_RUNTIME=ON")
endif()
if(MINE_BUILD_SWIFT_COMBINE)
  set(MINE_OPENCOMBINE_SOURCE_ARCHIVE "${CMAKE_SOURCE_DIR}/.cache/downloads/OpenCombine-619bbc8d09c42921745f38659aebc0fb9a9ccde3.tar.gz"
      CACHE FILEPATH "Offline locked MIT OpenCombine source archive")
  if(NOT EXISTS "${MINE_OPENCOMBINE_SOURCE_ARCHIVE}")
    message(FATAL_ERROR "Locked OpenCombine source archive missing. Use the URL/hash in third_party/opencombine.lock.json and pass MINE_OPENCOMBINE_SOURCE_ARCHIVE explicitly; no build-time download is performed.")
  endif()
  set(MINE_SWIFT_COMBINE_BUILD "${CMAKE_BINARY_DIR}/swift-combine")
  set(MINE_SWIFT_COMBINE_RUNTIME "${CMAKE_BINARY_DIR}/runtime/System/Library/Frameworks/Combine.framework/Versions/A/Combine")
  set(MINE_SWIFT_COMBINE_MODULE "${MINE_SWIFT_BUILD}/resource/macosx/Combine.swiftmodule")
  add_custom_command(OUTPUT "${MINE_SWIFT_COMBINE_BUILD}/Combine-record.json"
      "${MINE_SWIFT_COMBINE_RUNTIME}" "${MINE_SWIFT_COMBINE_MODULE}"
    COMMAND "${Python3_EXECUTABLE}" "${CMAKE_SOURCE_DIR}/tools/build_swift_combine.py"
      --root "${CMAKE_SOURCE_DIR}" --build "${MINE_SWIFT_COMBINE_BUILD}"
      --guest-build "${CMAKE_BINARY_DIR}" --swift-build "${MINE_SWIFT_BUILD}"
      --runtime "${CMAKE_BINARY_DIR}/runtime" --clang "${MINE_GUEST_CLANG}" --linker "${MINE_GUEST_LD}"
      --resource-dir "${MINE_GUEST_RESOURCE_DIR}" --libcxx-source "${MINE_LIBCXX_SOURCE}"
      --libcxxabi-source "${MINE_LIBCXXABI_SOURCE}" --archive "${MINE_OPENCOMBINE_SOURCE_ARCHIVE}"
    DEPENDS "${CMAKE_BINARY_DIR}/guest.stamp" "${MINE_SWIFT_BUILD}/build-record.json" "${MINE_SWIFT_RUNTIME}"
      tools/build_swift_combine.py third_party/opencombine.lock.json
      third_party/patches/opencombine-demand-clamp.patch "${MINE_OPENCOMBINE_SOURCE_ARCHIVE}"
      sdk/include/os/lock.h sdk/include/signal.h src/system/raise.c VERBATIM)
  add_custom_target(mine_swift_combine ALL DEPENDS "${MINE_SWIFT_COMBINE_BUILD}/Combine-record.json"
      "${MINE_SWIFT_COMBINE_RUNTIME}" "${MINE_SWIFT_COMBINE_MODULE}")
  add_dependencies(mine_swift_combine mine_swift_runtime)
  install(FILES third_party/opencombine.lock.json "${MINE_SWIFT_COMBINE_BUILD}/Combine-record.json"
      "${MINE_SWIFT_COMBINE_BUILD}/Combine-commands.json"
    DESTINATION share/mine/upstream/opencombine COMPONENT SwiftRuntime)
endif()
