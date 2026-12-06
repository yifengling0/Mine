# SPDX-License-Identifier: MIT
if(MINE_BUILD_SWIFTUI AND NOT MINE_BUILD_SWIFT_FOUNDATION)
  message(FATAL_ERROR "MINE_BUILD_SWIFTUI requires MINE_BUILD_SWIFT_FOUNDATION=ON")
endif()
if((MINE_BUILD_SWIFT_CONCURRENCY OR MINE_BUILD_SWIFTUI) AND NOT MINE_BUILD_SWIFT_RUNTIME)
  message(FATAL_ERROR "Swift concurrency requires MINE_BUILD_SWIFT_RUNTIME=ON")
endif()

if(MINE_BUILD_SWIFT_CONCURRENCY OR MINE_BUILD_SWIFTUI)
  set(SWIFTUI_BUILDER "${CMAKE_SOURCE_DIR}/tools/build_swiftui_hosting.py")
  set(SWIFTUI_BUILD_ARGS --root "${CMAKE_SOURCE_DIR}" --guest-build "${CMAKE_BINARY_DIR}"
      --swift-build "${MINE_SWIFT_BUILD}" --runtime "${CMAKE_BINARY_DIR}/runtime"
      --clang "${MINE_GUEST_CLANG}" --linker "${MINE_GUEST_LD}" --resource-dir "${MINE_GUEST_RESOURCE_DIR}"
      --libcxx-source "${MINE_LIBCXX_SOURCE}" --libcxxabi-source "${MINE_LIBCXXABI_SOURCE}")
  set(SWIFTUI_COREDATA_DEPS "${MINE_SWIFT_BUILD}/resource/macosx/CoreData.swiftmodule"
      "${CMAKE_BINARY_DIR}/runtime/System/Library/Frameworks/CoreData.framework/Versions/A/CoreData")
  set(SWIFTUI_BUILD_DEPS "${CMAKE_BINARY_DIR}/guest.stamp" "${MINE_SWIFT_BUILD}/build-record.json"
      "${MINE_SWIFT_RUNTIME}" "${SWIFTUI_BUILDER}" tools/build_swift_runtime.py
      third_party/swiftui-hosting.lock.json src/runtime/swift/DispatchExecutor.cpp sdk/include/module.modulemap "${MINE_GUEST_CLANG}" "${MINE_GUEST_LD}")
  set(SWIFT_CONCURRENCY_BUILD "${CMAKE_BINARY_DIR}/swift-concurrency")
  set(SWIFT_CONCURRENCY_RECORD "${SWIFT_CONCURRENCY_BUILD}/build-record.json")
  set(SWIFT_CONCURRENCY_IMAGE "${CMAKE_BINARY_DIR}/runtime/usr/lib/swift/libswift_Concurrency.dylib")
  set(SWIFT_CONCURRENCY_MODULE "${MINE_SWIFT_BUILD}/resource/macosx/_Concurrency.swiftmodule")
  add_custom_command(OUTPUT "${SWIFT_CONCURRENCY_RECORD}" "${SWIFT_CONCURRENCY_IMAGE}" "${SWIFT_CONCURRENCY_MODULE}"
    COMMAND "${Python3_EXECUTABLE}" "${SWIFTUI_BUILDER}" concurrency --build "${SWIFT_CONCURRENCY_BUILD}" ${SWIFTUI_BUILD_ARGS}
    DEPENDS ${SWIFTUI_BUILD_DEPS} third_party/patches/swift-concurrency-actor.patch
      src/runtime/swift/ConcurrencyPlatform.h src/runtime/swift/include/swift/Runtime/VoucherShims.h
    VERBATIM)
  add_custom_target(mine_swift_concurrency ALL DEPENDS "${SWIFT_CONCURRENCY_RECORD}"
      "${SWIFT_CONCURRENCY_IMAGE}" "${SWIFT_CONCURRENCY_MODULE}")
  add_dependencies(mine_swift_concurrency mine_swift_runtime)
  install(FILES "${SWIFT_CONCURRENCY_RECORD}" "${SWIFT_CONCURRENCY_BUILD}/commands.json"
      DESTINATION share/mine/upstream/swift-concurrency COMPONENT SwiftRuntime)
  # Clang-imported Darwin headers are also needed with concurrency alone.
  if(NOT MINE_BUILD_SWIFT_FOUNDATION)
    install(DIRECTORY sdk/include/ DESTINATION share/mine/sdk/include COMPONENT SwiftRuntime)
  endif()
endif()

# The overlays use the concurrency target above, and hosting consumes the overlays.
include(cmake/swift_uniformtypeidentifiers.cmake)

if(MINE_BUILD_SWIFTUI)
  set(MINE_COMPUTE_SOURCE_ARCHIVE "${CMAKE_SOURCE_DIR}/.cache/downloads/Compute-ef29bc336a16cee2091eb30b0a3aef606d2163d9.tar.gz"
      CACHE FILEPATH "Offline locked MIT Compute source archive")
  if(NOT EXISTS "${MINE_COMPUTE_SOURCE_ARCHIVE}")
    message(FATAL_ERROR "Locked Compute archive missing. Use third_party/swiftui-hosting.lock.json and pass MINE_COMPUTE_SOURCE_ARCHIVE explicitly.")
  endif()

  set(SWIFTUI_BUILD "${CMAKE_BINARY_DIR}/swift-ui")
  set(SWIFTUI_RECORD "${SWIFTUI_BUILD}/build-record.json")
  set(SWIFTUI_BUNDLE "${CMAKE_BINARY_DIR}/runtime/System/Library/Frameworks/SwiftUI.framework")
  if(TARGET mine_swift_uniformtypeidentifiers)
    set(SWIFTUI_UTI_ARG --swift-uti)
    set(SWIFTUI_UTI_DEPS "${MINE_SWIFT_UTI_MODULE}" "${MINE_SWIFT_UTI_RUNTIME}")
    set(SWIFTUI_UTI_TARGET mine_swift_uniformtypeidentifiers)
  endif()
  if(TARGET mine_swift_coretransferable)
    set(SWIFTUI_TRANSFER_ARG --swift-transferable)
    set(SWIFTUI_TRANSFER_DEPS "${transfer_module}" "${transfer_image}")
    set(SWIFTUI_TRANSFER_TARGET mine_swift_coretransferable)
  endif()
  set(SWIFTUI_SDK "${SWIFTUI_BUILD}/sdk/include/ComputeCxx")
  if(TARGET mine_swift_combine)
    set(SWIFTUI_COMBINE_TARGET mine_swift_combine)
  else()
    set(SWIFTUI_COMBINE_TARGET mine_swift_combine_subset)
  endif()
  set(SWIFTUI_OUTPUTS "${SWIFTUI_RECORD}" "${SWIFTUI_BUNDLE}/Versions/A/SwiftUI"
      "${SWIFTUI_SDK}/module.modulemap" "${MINE_SWIFT_BUILD}/resource/macosx/SwiftUI.swiftmodule")
  foreach(module IN ITEMS Compute OpenAttributeGraphShims OpenSwiftUI_SPI)
    list(APPEND SWIFTUI_OUTPUTS "${CMAKE_BINARY_DIR}/runtime/usr/lib/swift/lib${module}.dylib")
  endforeach()
  foreach(module IN ITEMS Compute OpenAttributeGraphShims)
    list(APPEND SWIFTUI_OUTPUTS "${MINE_SWIFT_BUILD}/resource/macosx/${module}.swiftmodule")
  endforeach()

  file(GLOB_RECURSE SWIFTUI_SOURCES CONFIGURE_DEPENDS
      "${CMAKE_SOURCE_DIR}/src/frameworks/SwiftUI/*" "${CMAKE_SOURCE_DIR}/sdk/include/OpenSwiftUI_SPI/*"
      "${CMAKE_SOURCE_DIR}/sdk/include/MineSwiftUIHosting/*")
  add_custom_command(OUTPUT ${SWIFTUI_OUTPUTS}
    BYPRODUCTS "${SWIFTUI_BUNDLE}/SwiftUI" "${SWIFTUI_BUNDLE}/Versions/Current"
    COMMAND "${Python3_EXECUTABLE}" "${SWIFTUI_BUILDER}" hosting --build "${SWIFTUI_BUILD}"
      ${SWIFTUI_BUILD_ARGS} ${SWIFTUI_UTI_ARG} ${SWIFTUI_TRANSFER_ARG} --compute-archive "${MINE_COMPUTE_SOURCE_ARCHIVE}"
      --mbedtls-source "${MINE_MBEDTLS_SOURCE}" --zlib-source "${MINE_ZLIB_SOURCE}"
    DEPENDS ${SWIFTUI_BUILD_DEPS} "${SWIFT_CONCURRENCY_RECORD}" "${SWIFT_CONCURRENCY_IMAGE}"
      "${SWIFT_CONCURRENCY_MODULE}" "${MINE_SWIFT_FOUNDATION_BUILD}/final-record.json"
      "${MINE_SWIFT_COREGRAPHICS_MODULE}" "${MINE_SWIFT_OBJECTIVEC_MODULE}"
      "${SWIFT_APPKIT_IMAGE}" "${SWIFT_APPKIT_MODULE}"
      "${CMAKE_BINARY_DIR}/runtime/System/Library/Frameworks/Combine.framework/Versions/A/Combine"
      "${MINE_SWIFT_BUILD}/resource/macosx/Combine.swiftmodule"
      "${MINE_DTS_IMAGE}" "${MINE_DTS_MODULE}"
      ${SWIFTUI_SOURCES} ${SWIFTUI_UTI_DEPS} ${SWIFTUI_TRANSFER_DEPS} ${SWIFTUI_COREDATA_DEPS}
      "${MINE_COMPUTE_SOURCE_ARCHIVE}" third_party/patches/swiftui-compute-platform.patch
      "${MINE_MBEDTLS_SOURCE}/library/sha1.c" "${MINE_MBEDTLS_SOURCE}/library/platform_util.c"
      "${MINE_MBEDTLS_SOURCE}/include/mbedtls/sha1.h" "${MINE_ZLIB_SOURCE}/zlib.h"
    VERBATIM)
  add_custom_target(mine_swiftui ALL DEPENDS ${SWIFTUI_OUTPUTS})
  add_dependencies(mine_swiftui mine_swift_foundation mine_swift_concurrency mine_swift_developer_tools_support
    mine_swift_appkit ${SWIFTUI_COMBINE_TARGET} ${SWIFTUI_UTI_TARGET} ${SWIFTUI_TRANSFER_TARGET})
  install(DIRECTORY "${SWIFTUI_SDK}/" DESTINATION share/mine/sdk/include/ComputeCxx COMPONENT SwiftRuntime)
  install(FILES third_party/swiftui-hosting.lock.json "${SWIFTUI_RECORD}" "${SWIFTUI_BUILD}/commands.json"
      DESTINATION share/mine/upstream/swiftui COMPONENT SwiftRuntime)
endif()
