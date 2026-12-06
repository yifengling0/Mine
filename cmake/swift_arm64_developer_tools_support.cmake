# SPDX-License-Identifier: MIT
set(MINE_SWIFT_ARM64_DTS_BUILD "${CMAKE_BINARY_DIR}/swift-arm64-developer-tools-support")
set(MINE_SWIFT_ARM64_DTS_RECORD "${MINE_SWIFT_ARM64_DTS_BUILD}/build-record.json")
set(MINE_SWIFT_ARM64_DTS_BUNDLE "${MINE_ARM64_RUNTIME}/System/Library/Frameworks/DeveloperToolsSupport.framework")
set(MINE_SWIFT_ARM64_DTS_IMAGE "${MINE_SWIFT_ARM64_DTS_BUNDLE}/Versions/A/DeveloperToolsSupport")
set(MINE_SWIFT_ARM64_DTS_MODULE "${MINE_SWIFT_ARM64_BUILD}/resource/macosx/DeveloperToolsSupport.swiftmodule")
set(MINE_SWIFT_ARM64_DTS_PREVIEW_ARGS)
set(MINE_SWIFT_ARM64_DTS_PREVIEW_DEPS)
if(TARGET mine_swift_arm64_concurrency)
  list(APPEND MINE_SWIFT_ARM64_DTS_PREVIEW_ARGS --previews)
  list(APPEND MINE_SWIFT_ARM64_DTS_PREVIEW_DEPS
    "${MINE_SWIFT_ARM64_CONCURRENCY}" "${MINE_SWIFT_ARM64_BUILD}/resource/macosx/_Concurrency.swiftmodule")
endif()
add_custom_command(OUTPUT "${MINE_SWIFT_ARM64_DTS_RECORD}" "${MINE_SWIFT_ARM64_DTS_IMAGE}" "${MINE_SWIFT_ARM64_DTS_MODULE}"
  BYPRODUCTS "${MINE_SWIFT_ARM64_DTS_BUNDLE}/DeveloperToolsSupport" "${MINE_SWIFT_ARM64_DTS_BUNDLE}/Versions/Current"
  COMMAND "${Python3_EXECUTABLE}" "${CMAKE_SOURCE_DIR}/tools/build_swift_developer_tools_support.py"
    --build "${MINE_SWIFT_ARM64_DTS_BUILD}" ${MINE_SWIFT_ARM64_ARGS}
    --foundation-build "${MINE_SWIFT_ARM64_FOUNDATION_BUILD}" ${MINE_SWIFT_ARM64_DTS_PREVIEW_ARGS}
  DEPENDS "${MINE_ARM64_BUILD_MANIFEST}"
    "${MINE_SWIFT_ARM64_BUILD}/build-record.json"
    "${MINE_SWIFT_ARM64_FOUNDATION_BUILD}/final-record.json" "${MINE_SWIFT_ARM64_FOUNDATION}"
    "${MINE_SWIFT_ARM64_FOUNDATION_MODULE}" "${MINE_SWIFT_ARM64_COREGRAPHICS}"
    ${MINE_SWIFT_ARM64_DTS_PREVIEW_DEPS}
    tools/build_swift_developer_tools_support.py tools/build_swift_sdk_overlays.py tools/build_swift_runtime.py
    src/frameworks/DeveloperToolsSupport/Swift/Resources.swift
    sdk/include/module.modulemap sdk/include/Foundation/NSBundle.h VERBATIM)
add_custom_target(mine_swift_arm64_developer_tools_support ALL DEPENDS
  "${MINE_SWIFT_ARM64_DTS_RECORD}" "${MINE_SWIFT_ARM64_DTS_IMAGE}" "${MINE_SWIFT_ARM64_DTS_MODULE}")
add_dependencies(mine_swift_arm64_developer_tools_support mine_swift_arm64_foundation)
if(TARGET mine_swift_arm64_concurrency)
  add_dependencies(mine_swift_arm64_developer_tools_support mine_swift_arm64_concurrency)
endif()
install(FILES "${MINE_SWIFT_ARM64_DTS_RECORD}"
  DESTINATION share/mine/upstream/swift/arm64/developer-tools-support COMPONENT SwiftRuntime)
