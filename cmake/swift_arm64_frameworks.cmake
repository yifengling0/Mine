# SPDX-License-Identifier: MIT

function(mine_arm64_swift_framework module tag)
  cmake_parse_arguments(FRAMEWORK "" "" "ARGS;DEPENDS;TARGETS;OUTPUTS" ${ARGN})
  set(build "${CMAKE_BINARY_DIR}/swift-arm64-${tag}")
  set(bundle "${MINE_ARM64_RUNTIME}/System/Library/Frameworks/${module}.framework")
  set(image "${bundle}/Versions/A/${module}")
  set(interface "${MINE_SWIFT_ARM64_BUILD}/resource/macosx/${module}.swiftmodule")
  set(record "${build}/build-record.json")
  set(builder "tools/build_swift_${tag}.py")
  set(lock "third_party/swift-${tag}.lock.json")
  add_custom_command(OUTPUT "${record}" "${image}" "${interface}" ${FRAMEWORK_OUTPUTS}
    BYPRODUCTS "${bundle}/${module}" "${bundle}/Versions/Current"
    COMMAND "${Python3_EXECUTABLE}" "${CMAKE_SOURCE_DIR}/${builder}"
      --root "${CMAKE_SOURCE_DIR}" --build "${build}" --guest-build "${CMAKE_BINARY_DIR}"
      --swift-build "${MINE_SWIFT_ARM64_BUILD}" --host-swift "${MINE_SWIFT_BUILD}"
      --foundation-build "${MINE_SWIFT_ARM64_FOUNDATION_BUILD}" --linker "${MINE_GUEST_LD}" --arch arm64
      ${FRAMEWORK_ARGS}
    DEPENDS "${MINE_ARM64_BUILD_MANIFEST}" "${MINE_ARM64_LIBSYSTEM}"
      "${MINE_SWIFT_ARM64_BUILD}/build-record.json" "${MINE_SWIFT_ARM64_CORE}"
      "${MINE_SWIFT_ARM64_FOUNDATION_BUILD}/final-record.json" "${MINE_SWIFT_ARM64_FOUNDATION}"
      "${MINE_SWIFT_ARM64_FOUNDATION_MODULE}" "${MINE_SWIFT_ARM64_FOUNDATION_ALIAS}"
      "${builder}" "${lock}" tools/guest_versions.py sdk/include/module.modulemap
      ${FRAMEWORK_DEPENDS} VERBATIM)
  add_custom_target(mine_swift_arm64_${tag} ALL DEPENDS "${record}" "${image}" "${interface}" ${FRAMEWORK_OUTPUTS})
  add_dependencies(mine_swift_arm64_${tag} mine_swift_arm64_foundation ${FRAMEWORK_TARGETS})
  install(FILES "${lock}" "${record}" "${build}/commands.json"
    DESTINATION share/mine/upstream/swift/arm64/${tag} COMPONENT SwiftRuntime)
endfunction()

file(GLOB arm64_cryptokit_sources CONFIGURE_DEPENDS "${CMAKE_SOURCE_DIR}/src/frameworks/CryptoKit/Swift/*.swift")
mine_arm64_swift_framework(CryptoKit cryptokit
  ARGS --runtime "${MINE_ARM64_RUNTIME}"
  DEPENDS ${arm64_cryptokit_sources} third_party/licenses/Swift-Crypto.txt third_party/licenses/OpenSSL.txt
    src/bridge/commoncrypto.cpp src/system/crypto_digest.c sdk/include/mine/crypto_digest.h)

if(TARGET mine_swift_arm64_dispatch)
  mine_arm64_swift_framework(Network network
    OUTPUTS "${MINE_ARM64_RUNTIME}/usr/lib/libnetwork.dylib"
    ARGS --runtime "${MINE_ARM64_RUNTIME}" --dispatch-build "${MINE_SWIFT_ARM64_DISPATCH_BUILD}"
      --clang "${MINE_ARM64_CLANG}"
    DEPENDS "${MINE_SWIFT_ARM64_DISPATCH_RECORD}" "${MINE_SWIFT_ARM64_DISPATCH_IMAGE}"
      "${MINE_SWIFT_ARM64_DISPATCH_MODULE}" "${MINE_ARM64_DISPATCH}"
      third_party/licenses/swift-LICENSE.txt
      src/frameworks/Network/Swift/NWPath.swift src/frameworks/Network/PathMonitor.m src/frameworks/Network/NWPath.m
      src/bridge/network_state.cpp src/bridge/network_events.hpp src/system/network_state.c
      sdk/include/mine/network_state_abi.h sdk/include/Network/MineNetworkShims.h
    TARGETS mine_swift_arm64_dispatch)
endif()

if(MINE_BUILD_SWIFT_IMAGEPLAYGROUND AND TARGET mine_swift_arm64_concurrency)
  mine_arm64_swift_framework(ImagePlayground imageplayground
    ARGS --concurrency-build "${MINE_SWIFT_ARM64_CONCURRENCY_BUILD}"
    DEPENDS "${MINE_SWIFT_ARM64_CONCURRENCY_BUILD}/build-record.json"
      "${MINE_SWIFT_ARM64_CONCURRENCY}" "${MINE_SWIFT_ARM64_BUILD}/resource/macosx/_Concurrency.swiftmodule"
      "${MINE_ARM64_RUNTIME}/System/Library/Frameworks/AppKit.framework/Versions/C/AppKit"
      sdk/include/AppKit/NSViewController.h src/frameworks/ImagePlayground/Swift/ImagePlayground.swift
    TARGETS mine_swift_arm64_concurrency)
endif()
