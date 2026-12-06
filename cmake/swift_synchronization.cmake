# SPDX-License-Identifier: MIT

function(mine_swift_synchronization target arch swift runtime system darwin_target darwin_record darwin_module)
  set(build "${CMAKE_BINARY_DIR}/${target}")
  set(record "${build}/build-record.json")
  set(image "${runtime}/usr/lib/swift/libswiftSynchronization.dylib")
  set(module "${swift}/resource/macosx/Synchronization.swiftmodule")
  add_custom_command(OUTPUT "${record}" "${image}" "${module}"
    COMMAND "${Python3_EXECUTABLE}" "${CMAKE_SOURCE_DIR}/tools/build_swift_synchronization.py"
      --root "${CMAKE_SOURCE_DIR}" --build "${build}" --guest-build "${CMAKE_BINARY_DIR}"
      --swift-build "${swift}" --runtime "${runtime}" --linker "${MINE_GUEST_LD}"
    DEPENDS "${system}" "${swift}/build-record.json" "${runtime}/usr/lib/swift/libswiftCore.dylib"
      "${darwin_record}" "${darwin_module}" "${runtime}/usr/lib/swift/libswiftDarwin.dylib"
      tools/build_swift_synchronization.py tools/build_swift_runtime.py tools/guest_versions.py
      third_party/swift-runtime.lock.json sdk/include/module.modulemap sdk/include/os/lock.h VERBATIM)
  string(REPLACE "-" "_" name "mine_${target}")
  add_custom_target(${name} ALL DEPENDS "${record}" "${image}" "${module}")
  add_dependencies(${name} ${darwin_target})
  install(FILES "${record}" DESTINATION share/mine/upstream/swift/${arch}/synchronization COMPONENT SwiftRuntime)
endfunction()

if(TARGET mine_swift_darwin)
  mine_swift_synchronization(swift-synchronization x86_64 "${MINE_SWIFT_BUILD}"
    "${CMAKE_BINARY_DIR}/runtime" "${CMAKE_BINARY_DIR}/guest.stamp" mine_swift_darwin
    "${MINE_SWIFT_DARWIN_BUILD}/Darwin-record.json" "${MINE_SWIFT_DARWIN_MODULE}")
endif()
if(TARGET mine_swift_arm64_darwin)
  mine_swift_synchronization(swift-arm64-synchronization arm64 "${MINE_SWIFT_ARM64_BUILD}"
    "${MINE_ARM64_RUNTIME}" "${MINE_ARM64_LIBSYSTEM}" mine_swift_arm64_darwin
    "${MINE_SWIFT_ARM64_DARWIN_RECORD}" "${MINE_SWIFT_ARM64_DARWIN_MODULE}")
endif()
