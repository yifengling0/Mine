# SPDX-License-Identifier: MIT
set(MINE_SWIFT_DARWIN_BUILD "${CMAKE_BINARY_DIR}/swift-darwin")
set(MINE_SWIFT_DARWIN_RUNTIME "${CMAKE_BINARY_DIR}/runtime/usr/lib/swift/libswiftDarwin.dylib")
set(MINE_SWIFT_DARWIN_MODULE "${MINE_SWIFT_BUILD}/resource/macosx/Darwin.swiftmodule")
set(MINE_SWIFT_DARWIN_LOCK "${CMAKE_SOURCE_DIR}/third_party/swift-darwin.lock.json")
set(darwin_compatibility_images)
foreach(index RANGE 1 3)
  list(APPEND darwin_compatibility_images
    "${CMAKE_BINARY_DIR}/runtime/usr/lib/swift/libswift_DarwinFoundation${index}.dylib")
endforeach()
add_custom_command(OUTPUT "${MINE_SWIFT_DARWIN_BUILD}/Darwin-record.json"
    "${MINE_SWIFT_DARWIN_RUNTIME}" "${MINE_SWIFT_DARWIN_MODULE}" ${darwin_compatibility_images}
  COMMAND "${Python3_EXECUTABLE}" "${CMAKE_SOURCE_DIR}/tools/build_swift_sdk_overlays.py" Darwin
    --root "${CMAKE_SOURCE_DIR}" --build "${MINE_SWIFT_DARWIN_BUILD}"
    --guest-build "${CMAKE_BINARY_DIR}" --swift-build "${MINE_SWIFT_BUILD}"
    --runtime "${CMAKE_BINARY_DIR}/runtime" --linker "${MINE_GUEST_LD}" --clang "${MINE_GUEST_CLANG}"
  DEPENDS "${MINE_SWIFT_BUILD}/build-record.json" "${MINE_SWIFT_RUNTIME}"
    "${CMAKE_BINARY_DIR}/guest.stamp" tools/build_swift_sdk_overlays.py "${MINE_SWIFT_DARWIN_LOCK}"
    "${MINE_SWIFT_ERRNO_BUILD}/_errno-record.json" "${MINE_SWIFT_ERRNO_RUNTIME}" "${MINE_SWIFT_ERRNO_MODULE}"
    src/runtime/swift/Darwin.swift sdk/include/module.modulemap
    sdk/include/MacTypes.h sdk/include/fcntl.h sdk/include/unistd.h sdk/include/stdio.h
    sdk/include/math.h sdk/include/signal.h sdk/include/time.h sdk/include/sys/time.h VERBATIM)
add_custom_target(mine_swift_darwin ALL DEPENDS "${MINE_SWIFT_DARWIN_BUILD}/Darwin-record.json"
  "${MINE_SWIFT_DARWIN_RUNTIME}" "${MINE_SWIFT_DARWIN_MODULE}" ${darwin_compatibility_images})
add_dependencies(mine_swift_darwin mine_swift_runtime mine_swift_errno)
install(FILES "${MINE_SWIFT_DARWIN_LOCK}" "${MINE_SWIFT_DARWIN_BUILD}/Darwin-record.json"
  "${MINE_SWIFT_DARWIN_BUILD}/Darwin-commands.json"
  DESTINATION share/mine/upstream/swift-darwin COMPONENT SwiftRuntime)
