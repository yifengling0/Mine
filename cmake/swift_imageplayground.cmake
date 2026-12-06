# SPDX-License-Identifier: MIT
option(MINE_BUILD_SWIFT_IMAGEPLAYGROUND "Build the source Image Playground controller" OFF)
if(MINE_BUILD_SWIFT_IMAGEPLAYGROUND AND (NOT MINE_BUILD_SWIFT_FOUNDATION OR NOT TARGET mine_swift_concurrency))
  message(FATAL_ERROR "MINE_BUILD_SWIFT_IMAGEPLAYGROUND requires Swift Foundation and Swift concurrency")
endif()
if(MINE_BUILD_SWIFT_IMAGEPLAYGROUND)
  set(IMAGEPLAYGROUND_BUILD "${CMAKE_BINARY_DIR}/swift-imageplayground")
  set(IMAGEPLAYGROUND_BUNDLE "${CMAKE_BINARY_DIR}/runtime/System/Library/Frameworks/ImagePlayground.framework")
  set(IMAGEPLAYGROUND_IMAGE "${IMAGEPLAYGROUND_BUNDLE}/Versions/A/ImagePlayground")
  set(IMAGEPLAYGROUND_MODULE "${MINE_SWIFT_BUILD}/resource/macosx/ImagePlayground.swiftmodule")
  set(IMAGEPLAYGROUND_RECORD "${IMAGEPLAYGROUND_BUILD}/build-record.json")
  add_custom_command(OUTPUT "${IMAGEPLAYGROUND_RECORD}" "${IMAGEPLAYGROUND_IMAGE}" "${IMAGEPLAYGROUND_MODULE}"
    BYPRODUCTS "${IMAGEPLAYGROUND_BUNDLE}/ImagePlayground" "${IMAGEPLAYGROUND_BUNDLE}/Versions/Current"
    COMMAND "${Python3_EXECUTABLE}" "${CMAKE_SOURCE_DIR}/tools/build_swift_imageplayground.py"
      --root "${CMAKE_SOURCE_DIR}" --build "${IMAGEPLAYGROUND_BUILD}" --guest-build "${CMAKE_BINARY_DIR}"
      --swift-build "${MINE_SWIFT_BUILD}" --foundation-build "${MINE_SWIFT_FOUNDATION_BUILD}"
      --concurrency-build "${SWIFT_CONCURRENCY_BUILD}" --linker "${MINE_GUEST_LD}"
    DEPENDS "${CMAKE_BINARY_DIR}/guest.stamp" "${MINE_SWIFT_FOUNDATION_BUILD}/final-record.json"
      "${MINE_SWIFT_BUILD}/build-record.json" "${SWIFT_CONCURRENCY_RECORD}"
      "${SWIFT_CONCURRENCY_IMAGE}" "${SWIFT_CONCURRENCY_MODULE}"
      "${SWIFT_APPKIT_IMAGE}" "${SWIFT_APPKIT_MODULE}"
      tools/build_swift_imageplayground.py third_party/swift-imageplayground.lock.json
      sdk/include/module.modulemap sdk/include/AppKit/NSViewController.h
      src/frameworks/ImagePlayground/Swift/ImagePlayground.swift VERBATIM)
  add_custom_target(mine_swift_imageplayground ALL DEPENDS
    "${IMAGEPLAYGROUND_RECORD}" "${IMAGEPLAYGROUND_IMAGE}" "${IMAGEPLAYGROUND_MODULE}")
  add_dependencies(mine_swift_imageplayground mine_swift_foundation mine_swift_concurrency mine_swift_appkit)
  install(FILES "${IMAGEPLAYGROUND_RECORD}" "${IMAGEPLAYGROUND_BUILD}/commands.json"
      third_party/swift-imageplayground.lock.json
      DESTINATION share/mine/upstream/swift-imageplayground COMPONENT SwiftRuntime)
endif()
