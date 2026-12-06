# SPDX-License-Identifier: MIT
if(MINE_BUILD_SWIFT_DISPATCH AND NOT MINE_BUILD_SWIFT_RUNTIME)
  message(FATAL_ERROR "MINE_BUILD_SWIFT_DISPATCH requires MINE_BUILD_SWIFT_RUNTIME=ON")
endif()
if(MINE_BUILD_SWIFT_DISPATCH AND NOT MINE_BUILD_SWIFT_FOUNDATION)
  message(FATAL_ERROR "MINE_BUILD_SWIFT_DISPATCH requires MINE_BUILD_SWIFT_FOUNDATION for the normal ObjectiveC overlay target")
endif()
if(MINE_BUILD_SWIFT_DISPATCH)
  set(MINE_SWIFT_DISPATCH_BUILD "${CMAKE_BINARY_DIR}/swift-dispatch")
  set(MINE_SWIFT_DISPATCH_RUNTIME "${CMAKE_BINARY_DIR}/runtime/usr/lib/swift/libswiftDispatch.dylib")
  set(MINE_SWIFT_DISPATCH_MODULE "${MINE_SWIFT_BUILD}/resource/macosx/Dispatch.swiftmodule")
  set(MINE_SWIFT_DISPATCH_RECORD "${MINE_SWIFT_DISPATCH_BUILD}/Dispatch-record.json")
  if(TARGET mine_swift_concurrency)
    list(APPEND MINE_SWIFT_DISPATCH_ARGS --dispatch-concurrency)
    set(MINE_SWIFT_DISPATCH_CONCURRENCY_DEPS "${SWIFT_CONCURRENCY_RECORD}" "${SWIFT_CONCURRENCY_IMAGE}" "${SWIFT_CONCURRENCY_MODULE}")
    set(MINE_SWIFT_DISPATCH_CONCURRENCY_TARGET mine_swift_concurrency)
  endif()
  if(TARGET mine_swift_combine)
    list(APPEND MINE_SWIFT_DISPATCH_ARGS --dispatch-combine)
    set(MINE_SWIFT_DISPATCH_COMBINE_DEPS "${MINE_SWIFT_COMBINE_BUILD}/Combine-record.json"
      "${MINE_SWIFT_COMBINE_RUNTIME}" "${MINE_SWIFT_COMBINE_MODULE}")
    set(MINE_SWIFT_DISPATCH_COMBINE_TARGET mine_swift_combine)
  endif()
  file(GLOB MINE_SWIFT_DISPATCH_SOURCES CONFIGURE_DEPENDS "${CMAKE_SOURCE_DIR}/src/libraries/SwiftDispatch/*.swift")
  add_custom_command(OUTPUT "${MINE_SWIFT_DISPATCH_RECORD}" "${MINE_SWIFT_DISPATCH_RUNTIME}" "${MINE_SWIFT_DISPATCH_MODULE}"
    COMMAND "${Python3_EXECUTABLE}" "${CMAKE_SOURCE_DIR}/tools/build_swift_sdk_overlays.py" Dispatch ${MINE_SWIFT_DISPATCH_ARGS}
      --root "${CMAKE_SOURCE_DIR}" --build "${MINE_SWIFT_DISPATCH_BUILD}" --guest-build "${CMAKE_BINARY_DIR}"
      --swift-build "${MINE_SWIFT_BUILD}" --runtime "${CMAKE_BINARY_DIR}/runtime"
      --linker "${MINE_GUEST_LD}" --clang "${MINE_GUEST_CLANG}"
    DEPENDS "${CMAKE_BINARY_DIR}/guest.stamp" "${MINE_SWIFT_BUILD}/build-record.json"
      "${MINE_SWIFT_RUNTIME}" "${MINE_SWIFT_OVERLAYS_BUILD}/ObjectiveC-record.json"
      "${MINE_SWIFT_OBJECTIVEC_RUNTIME}" "${MINE_SWIFT_OBJECTIVEC_MODULE}"
      "${CMAKE_BINARY_DIR}/runtime/usr/lib/system/libdispatch.dylib"
      ${MINE_SWIFT_DISPATCH_CONCURRENCY_DEPS} ${MINE_SWIFT_DISPATCH_COMBINE_DEPS}
      tools/build_swift_sdk_overlays.py third_party/swift-dispatch.lock.json
      ${MINE_SWIFT_DISPATCH_SOURCES} src/libraries/SwiftDispatch/Dispatch.mm
      sdk/include/module.modulemap sdk/include/dispatch/module.modulemap sdk/include/dispatch/Dispatch.apinotes
      sdk/include/MineDispatchOverlayShims.h sdk/include/sys/qos.h sdk/include/swift/Runtime/Debug.h VERBATIM)
  add_custom_target(mine_swift_dispatch ALL DEPENDS "${MINE_SWIFT_DISPATCH_RECORD}"
    "${MINE_SWIFT_DISPATCH_RUNTIME}" "${MINE_SWIFT_DISPATCH_MODULE}")
  add_dependencies(mine_swift_dispatch mine_swift_runtime mine_swift_objectivec mine_guest
    ${MINE_SWIFT_DISPATCH_CONCURRENCY_TARGET} ${MINE_SWIFT_DISPATCH_COMBINE_TARGET})
  install(FILES "${MINE_SWIFT_DISPATCH_RECORD}" "${MINE_SWIFT_DISPATCH_BUILD}/Dispatch-commands.json"
      third_party/swift-dispatch.lock.json DESTINATION share/mine/upstream/swift-dispatch COMPONENT SwiftRuntime)
  install(DIRECTORY "${CMAKE_BINARY_DIR}/dispatch-source/dispatch/" DESTINATION share/mine/sdk/include/dispatch
      COMPONENT SwiftRuntime FILES_MATCHING PATTERN "*.h")
  install(FILES "${CMAKE_BINARY_DIR}/dispatch-source/os/object.h" "${CMAKE_BINARY_DIR}/dispatch-source/os/generic_base.h"
      "${CMAKE_BINARY_DIR}/dispatch-source/os/generic_unix_base.h" DESTINATION share/mine/sdk/include/os COMPONENT SwiftRuntime)
endif()

include(cmake/swift_network.cmake)
