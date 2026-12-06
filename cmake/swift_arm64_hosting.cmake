# SPDX-License-Identifier: MIT
# Source ARM hosting profile: SwiftUI/Compute need macOS 15.0. The optional
# Dispatch async and DTS preview closure also uses the existing 15.0 runtime.
# This file is included after the sole final ARM Foundation provider is defined.
set(MINE_SWIFT_ARM64_COREDATA_BUILD "${CMAKE_BINARY_DIR}/swift-arm64-coredata")
set(MINE_SWIFT_ARM64_COREDATA_RECORD "${MINE_SWIFT_ARM64_COREDATA_BUILD}/CoreData-record.json")
set(MINE_SWIFT_ARM64_COREDATA_IMAGE "${MINE_ARM64_RUNTIME}/System/Library/Frameworks/CoreData.framework/Versions/A/CoreData")
set(MINE_SWIFT_ARM64_COREDATA_LEGACY "${MINE_ARM64_RUNTIME}/usr/lib/swift/libswiftCoreData.dylib")
set(MINE_SWIFT_ARM64_COREDATA_MODULE "${MINE_SWIFT_ARM64_BUILD}/resource/macosx/CoreData.swiftmodule")
add_custom_command(OUTPUT "${MINE_SWIFT_ARM64_COREDATA_RECORD}"
    "${MINE_SWIFT_ARM64_COREDATA_IMAGE}" "${MINE_SWIFT_ARM64_COREDATA_LEGACY}" "${MINE_SWIFT_ARM64_COREDATA_MODULE}"
  COMMAND "${Python3_EXECUTABLE}" "${CMAKE_SOURCE_DIR}/tools/build_swift_sdk_overlays.py" CoreData
    --build "${MINE_SWIFT_ARM64_COREDATA_BUILD}" ${MINE_SWIFT_ARM64_ARGS}
    --foundation-build "${MINE_SWIFT_ARM64_FOUNDATION_BUILD}"
    --linker "${MINE_GUEST_LD}" --clang "${MINE_ARM64_CLANG}"
  DEPENDS "${MINE_ARM64_BUILD_MANIFEST}"
    "${CMAKE_BINARY_DIR}/arm64-objects/guest-bootstrap/System/Library/Frameworks/CoreData.framework/Versions/A/CoreData"
    "${MINE_SWIFT_ARM64_BUILD}/build-record.json"
    "${MINE_SWIFT_ARM64_FOUNDATION_BUILD}/final-record.json" "${MINE_SWIFT_ARM64_FOUNDATION}"
    "${MINE_SWIFT_ARM64_FOUNDATION_MODULE}" "${MINE_SWIFT_ARM64_COREGRAPHICS_MODULE}"
    "${MINE_SWIFT_ARM64_COMBINE_IMAGE}" "${MINE_SWIFT_ARM64_COMBINE_MODULE}"
    "${MINE_SWIFT_ARM64_CONCURRENCY_BUILD}/build-record.json" "${MINE_SWIFT_ARM64_CONCURRENCY}"
    "${MINE_SWIFT_ARM64_BUILD}/resource/macosx/_Concurrency.swiftmodule"
    tools/build_swift_sdk_overlays.py tools/build_swift_runtime.py third_party/swift-coredata.lock.json
    sdk/include/module.modulemap sdk/include/CoreData/CoreData.h sdk/include/CoreData/MineObservation.h
    src/frameworks/CoreData/ManagedObjectPublishing.m
    src/frameworks/CoreData/Swift/ManagedObjectPublishing.swift
    src/frameworks/CoreData/Swift/CoreDataConveniences.swift VERBATIM)
add_custom_target(mine_swift_arm64_coredata ALL DEPENDS "${MINE_SWIFT_ARM64_COREDATA_RECORD}"
  "${MINE_SWIFT_ARM64_COREDATA_IMAGE}" "${MINE_SWIFT_ARM64_COREDATA_LEGACY}" "${MINE_SWIFT_ARM64_COREDATA_MODULE}")
add_dependencies(mine_swift_arm64_coredata mine_swift_arm64_foundation mine_swift_arm64_concurrency)
if(TARGET mine_swift_arm64_combine)
  add_dependencies(mine_swift_arm64_coredata mine_swift_arm64_combine)
endif()
install(FILES third_party/swift-coredata.lock.json "${MINE_SWIFT_ARM64_COREDATA_RECORD}"
  "${MINE_SWIFT_ARM64_COREDATA_BUILD}/CoreData-commands.json"
  DESTINATION share/mine/upstream/swift/arm64/coredata COMPONENT SwiftRuntime)

set(MINE_SWIFT_ARM64_UI_BUILD "${CMAKE_BINARY_DIR}/swift-arm64-ui")
set(MINE_SWIFT_ARM64_UI_RECORD "${MINE_SWIFT_ARM64_UI_BUILD}/build-record.json")
set(MINE_SWIFT_ARM64_UI_BUNDLE "${MINE_ARM64_RUNTIME}/System/Library/Frameworks/SwiftUI.framework")
set(MINE_SWIFT_ARM64_UI_SDK "${MINE_SWIFT_ARM64_UI_BUILD}/sdk/include/ComputeCxx")
if(TARGET mine_swift_arm64_uniformtypeidentifiers)
  set(arm_swiftui_uti_arg --swift-uti)
  set(arm_swiftui_uti_inputs
    "${MINE_ARM64_RUNTIME}/usr/lib/swift/libswiftUniformTypeIdentifiers.dylib"
    "${MINE_SWIFT_ARM64_BUILD}/resource/macosx/UniformTypeIdentifiers.swiftmodule")
endif()
if(TARGET mine_swift_arm64_coretransferable)
  set(arm_swiftui_transfer_arg --swift-transferable)
  set(arm_swiftui_transfer_inputs
    "${MINE_ARM64_RUNTIME}/System/Library/Frameworks/CoreTransferable.framework/Versions/A/CoreTransferable"
    "${MINE_SWIFT_ARM64_BUILD}/resource/macosx/CoreTransferable.swiftmodule")
endif()
set(MINE_SWIFT_ARM64_UI_OUTPUTS "${MINE_SWIFT_ARM64_UI_RECORD}"
  "${MINE_SWIFT_ARM64_UI_BUNDLE}/Versions/A/SwiftUI" "${MINE_SWIFT_ARM64_UI_SDK}/module.modulemap"
  "${MINE_SWIFT_ARM64_BUILD}/resource/macosx/SwiftUI.swiftmodule")
foreach(module IN ITEMS Compute OpenAttributeGraphShims OpenSwiftUI_SPI)
  list(APPEND MINE_SWIFT_ARM64_UI_OUTPUTS "${MINE_ARM64_RUNTIME}/usr/lib/swift/lib${module}.dylib")
endforeach()
foreach(module IN ITEMS Compute OpenAttributeGraphShims)
  list(APPEND MINE_SWIFT_ARM64_UI_OUTPUTS "${MINE_SWIFT_ARM64_BUILD}/resource/macosx/${module}.swiftmodule")
endforeach()
file(GLOB_RECURSE MINE_SWIFT_ARM64_UI_SOURCES CONFIGURE_DEPENDS
  "${CMAKE_SOURCE_DIR}/src/frameworks/SwiftUI/*" "${CMAKE_SOURCE_DIR}/sdk/include/OpenSwiftUI_SPI/*"
  "${CMAKE_SOURCE_DIR}/sdk/include/MineSwiftUIHosting/*")
add_custom_command(OUTPUT ${MINE_SWIFT_ARM64_UI_OUTPUTS}
  BYPRODUCTS "${MINE_SWIFT_ARM64_UI_BUNDLE}/SwiftUI" "${MINE_SWIFT_ARM64_UI_BUNDLE}/Versions/Current"
  COMMAND "${Python3_EXECUTABLE}" "${CMAKE_SOURCE_DIR}/tools/build_swiftui_hosting.py" hosting
    --build "${MINE_SWIFT_ARM64_UI_BUILD}" ${MINE_SWIFT_ARM64_ARGS}
    --clang "${MINE_ARM64_CLANG}" --resource-dir "${MINE_GUEST_RESOURCE_DIR}"
    --libcxx-source "${MINE_LIBCXX_SOURCE}" --libcxxabi-source "${MINE_LIBCXXABI_SOURCE}"
    --compute-archive "${MINE_COMPUTE_SOURCE_ARCHIVE}" --mbedtls-source "${MINE_MBEDTLS_SOURCE}"
    --zlib-source "${MINE_ZLIB_SOURCE}" ${arm_swiftui_uti_arg} ${arm_swiftui_transfer_arg}
  DEPENDS "${MINE_ARM64_BUILD_MANIFEST}" "${MINE_SWIFT_ARM64_BUILD}/build-record.json"
    "${MINE_SWIFT_ARM64_CORE}" "${MINE_SWIFT_ARM64_CONCURRENCY_BUILD}/build-record.json"
    "${MINE_SWIFT_ARM64_CONCURRENCY}" "${MINE_SWIFT_ARM64_BUILD}/resource/macosx/_Concurrency.swiftmodule"
    "${MINE_SWIFT_ARM64_FOUNDATION_BUILD}/final-record.json" "${MINE_SWIFT_ARM64_FOUNDATION}"
    "${MINE_SWIFT_ARM64_FOUNDATION_MODULE}" "${MINE_SWIFT_ARM64_COREGRAPHICS_MODULE}"
    "${MINE_SWIFT_ARM64_BUILD}/resource/macosx/ObjectiveC.swiftmodule"
    "${MINE_ARM64_RUNTIME}/System/Library/Frameworks/AppKit.framework/Versions/C/AppKit"
    "${MINE_SWIFT_ARM64_BUILD}/resource/macosx/AppKit.swiftmodule"
    "${MINE_SWIFT_ARM64_COMBINE_IMAGE}" "${MINE_SWIFT_ARM64_COMBINE_MODULE}"
    "${MINE_SWIFT_ARM64_COREFOUNDATION_IMAGE}" "${MINE_SWIFT_ARM64_COREFOUNDATION_MODULE}"
    "${MINE_SWIFT_ARM64_DISPATCH_IMAGE}" "${MINE_SWIFT_ARM64_DISPATCH_MODULE}"
    "${MINE_SWIFT_ARM64_DTS_IMAGE}" "${MINE_SWIFT_ARM64_DTS_MODULE}"
    "${MINE_SWIFT_ARM64_COREDATA_MODULE}" "${MINE_SWIFT_ARM64_COREDATA_IMAGE}"
    ${arm_swiftui_uti_inputs} ${arm_swiftui_transfer_inputs}
    tools/build_swiftui_hosting.py tools/build_swift_runtime.py tools/build_guest.py
    third_party/swiftui-hosting.lock.json third_party/patches/swiftui-compute-platform.patch
    ${MINE_SWIFT_ARM64_UI_SOURCES} "${MINE_COMPUTE_SOURCE_ARCHIVE}"
    "${MINE_MBEDTLS_SOURCE}/library/sha1.c" "${MINE_MBEDTLS_SOURCE}/library/platform_util.c"
    "${MINE_MBEDTLS_SOURCE}/include/mbedtls/sha1.h" "${MINE_ZLIB_SOURCE}/zlib.h" VERBATIM)
add_custom_target(mine_swift_arm64_swiftui ALL DEPENDS ${MINE_SWIFT_ARM64_UI_OUTPUTS})
add_dependencies(mine_swift_arm64_swiftui mine_swift_arm64_foundation mine_swift_arm64_concurrency
  mine_swift_arm64_developer_tools_support mine_swift_arm64_corefoundation mine_swift_arm64_dispatch mine_swift_arm64_combine
  mine_swift_arm64_coredata mine_swift_arm64_appkit)
if(TARGET mine_swift_arm64_uniformtypeidentifiers)
  add_dependencies(mine_swift_arm64_swiftui mine_swift_arm64_uniformtypeidentifiers)
endif()
if(TARGET mine_swift_arm64_coretransferable)
  add_dependencies(mine_swift_arm64_swiftui mine_swift_arm64_coretransferable)
endif()
if(TARGET mine_swiftui)
  # Avoid two large hosting frontends running together during a unified build.
  add_dependencies(mine_swift_arm64_swiftui mine_swiftui)
endif()
install(DIRECTORY "${MINE_SWIFT_ARM64_UI_SDK}/"
  DESTINATION share/mine/sdk/include/arm64/ComputeCxx COMPONENT SwiftRuntime)
install(FILES third_party/swiftui-hosting.lock.json "${MINE_SWIFT_ARM64_UI_RECORD}"
  "${MINE_SWIFT_ARM64_UI_BUILD}/commands.json"
  DESTINATION share/mine/upstream/swift/arm64/swiftui COMPONENT SwiftRuntime)
