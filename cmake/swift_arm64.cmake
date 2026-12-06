# SPDX-License-Identifier: MIT
# Architecture-local products share only the verified upstream/compiler inputs.
if(MINE_BUILD_SWIFT_RUNTIME AND MINE_BUILD_SWIFT_ARM64_RUNTIME AND TARGET mine_arm64_runtime)
  if(MINE_BUILD_SWIFT_ARM64_SWIFTUI AND
      (NOT MINE_BUILD_SWIFTUI OR NOT MINE_BUILD_SWIFT_FOUNDATION OR NOT MINE_BUILD_SWIFT_ARM64_FOUNDATION OR
       NOT MINE_BUILD_SWIFT_ARM64_SDK OR NOT MINE_BUILD_SWIFT_COMBINE OR NOT MINE_BUILD_SWIFT_DISPATCH))
    message(FATAL_ERROR "ARM SwiftUI requires source SwiftUI, ARM Foundation/SDK, real source Combine and Swift Dispatch")
  endif()
  set(MINE_SWIFT_ARM64_BUILD "${CMAKE_BINARY_DIR}/swift-arm64")
  set(MINE_SWIFT_ARM64_CORE "${MINE_ARM64_RUNTIME}/usr/lib/swift/libswiftCore.dylib")
  set(MINE_SWIFT_ARM64_ARGS
    --root "${CMAKE_SOURCE_DIR}" --guest-build "${CMAKE_BINARY_DIR}"
    --swift-build "${MINE_SWIFT_ARM64_BUILD}" --runtime "${MINE_ARM64_RUNTIME}"
    --linker "${MINE_GUEST_LD}")
  set(MINE_SWIFT_ARM64_LINK_ARGS)
  set(MINE_SWIFT_ARM64_LINK_DEPENDS)
  set(MINE_SWIFT_ARM64_FOUNDATION_INPUT "${MINE_ARM64_RUNTIME}/System/Library/Frameworks/Foundation.framework/Versions/C/Foundation")
  if(MINE_BUILD_SWIFT_FOUNDATION AND MINE_BUILD_SWIFT_ARM64_FOUNDATION)
    set(MINE_SWIFT_ARM64_FOUNDATION_BUILD "${CMAKE_BINARY_DIR}/swift-arm64-foundation")
    set(MINE_SWIFT_ARM64_FOUNDATION_BOOTSTRAP "${MINE_SWIFT_ARM64_FOUNDATION_BUILD}/bootstrap-record.json")
    add_custom_command(OUTPUT "${MINE_SWIFT_ARM64_FOUNDATION_BOOTSTRAP}"
      COMMAND "${Python3_EXECUTABLE}" "${CMAKE_SOURCE_DIR}/tools/build_swift_foundation.py" bootstrap
        --build "${MINE_SWIFT_ARM64_FOUNDATION_BUILD}" ${MINE_SWIFT_ARM64_ARGS} --arch arm64
      DEPENDS mine_arm64_runtime "${MINE_ARM64_BUILD_MANIFEST}" ${MINE_ARM64_SWIFT_BOOTSTRAP}
        tools/build_swift_foundation.py tools/build_swift_runtime.py VERBATIM)
    set(MINE_SWIFT_ARM64_LINK_ARGS --link-runtime "${MINE_SWIFT_ARM64_FOUNDATION_BUILD}/bootstrap-runtime")
    set(MINE_SWIFT_ARM64_LINK_DEPENDS "${MINE_SWIFT_ARM64_FOUNDATION_BOOTSTRAP}")
    set(MINE_SWIFT_ARM64_FOUNDATION_INPUT
      "${CMAKE_BINARY_DIR}/arm64-objects/guest-bootstrap/System/Library/Frameworks/Foundation.framework/Versions/C/Foundation")
  endif()
  add_custom_command(OUTPUT "${MINE_SWIFT_ARM64_BUILD}/build-record.json" "${MINE_SWIFT_ARM64_CORE}"
    COMMAND "${Python3_EXECUTABLE}" "${CMAKE_SOURCE_DIR}/tools/build_swift_runtime.py"
      --root "${CMAKE_SOURCE_DIR}" --build "${MINE_SWIFT_ARM64_BUILD}"
      --guest-build "${CMAKE_BINARY_DIR}" --runtime "${MINE_ARM64_RUNTIME}"
      --target arm64-apple-macosx11.0 --shared-input-build "${MINE_SWIFT_BUILD}"
      --clang "${MINE_ARM64_CLANG}" --linker "${MINE_GUEST_LD}" --resource-dir "${MINE_GUEST_RESOURCE_DIR}"
      --libcxx-source "${MINE_LIBCXX_SOURCE}" --libcxxabi-source "${MINE_LIBCXXABI_SOURCE}"
      --compiler-rt-source "${MINE_COMPILER_RT_SOURCE}" --math-source "${MINE_MATH_SOURCE}"
      --blocks-source "${MINE_BLOCKS_SOURCE}"
      --swift-source-archive "${MINE_SWIFT_SOURCE_ARCHIVE}" --host-toolchain-archive "${MINE_SWIFT_HOST_ARCHIVE}"
      ${MINE_SWIFT_ARM64_LINK_ARGS}
    DEPENDS mine_arm64_runtime "${MINE_SWIFT_BUILD}/build-record.json"
      ${MINE_SWIFT_ARM64_LINK_DEPENDS}
      "${MINE_SWIFT_RUNTIME}" "${MINE_ARM64_MATH}" "${MINE_ARM64_OBJC}" "${MINE_ARM64_CXX}"
      "${MINE_SWIFT_ARM64_FOUNDATION_INPUT}"
      "${MINE_ARM64_RUNTIME}/System/Library/Frameworks/CoreFoundation.framework/Versions/A/CoreFoundation"
      tools/build_swift_runtime.py tools/build_guest.py third_party/swift-runtime.lock.json
      third_party/recipes/swift-runtime.json third_party/recipes/openlibm.json src/runtime/swift/mine_swift_platform.c
      "${MINE_SWIFT_SOURCE_ARCHIVE}" "${MINE_SWIFT_HOST_IDENTITY}" VERBATIM)
  add_custom_target(mine_swift_arm64_runtime ALL DEPENDS
    "${MINE_SWIFT_ARM64_BUILD}/build-record.json" "${MINE_SWIFT_ARM64_CORE}")
  add_dependencies(mine_swift_arm64_runtime mine_arm64_runtime mine_swift_runtime)

  set(MINE_SWIFT_ARM64_OBJC_BUILD "${CMAKE_BINARY_DIR}/swift-arm64-objectivec")
  set(MINE_SWIFT_ARM64_OBJC "${MINE_ARM64_RUNTIME}/usr/lib/swift/libswiftObjectiveC.dylib")
  add_custom_command(OUTPUT "${MINE_SWIFT_ARM64_OBJC_BUILD}/ObjectiveC-record.json" "${MINE_SWIFT_ARM64_OBJC}"
      "${MINE_SWIFT_ARM64_BUILD}/resource/macosx/ObjectiveC.swiftmodule"
    COMMAND "${Python3_EXECUTABLE}" "${CMAKE_SOURCE_DIR}/tools/build_swift_sdk_overlays.py" ObjectiveC
      --build "${MINE_SWIFT_ARM64_OBJC_BUILD}" ${MINE_SWIFT_ARM64_ARGS} --clang "${MINE_ARM64_CLANG}"
    DEPENDS "${MINE_SWIFT_ARM64_BUILD}/build-record.json" "${MINE_SWIFT_ARM64_CORE}"
      tools/build_swift_sdk_overlays.py tools/build_swift_runtime.py third_party/swift-sdk-overlays.lock.json
      src/runtime/swift/ObjectiveC.swift sdk/include/module.modulemap VERBATIM)
  add_custom_target(mine_swift_arm64_objectivec ALL DEPENDS
    "${MINE_SWIFT_ARM64_OBJC_BUILD}/ObjectiveC-record.json" "${MINE_SWIFT_ARM64_OBJC}"
    "${MINE_SWIFT_ARM64_BUILD}/resource/macosx/ObjectiveC.swiftmodule")
  add_dependencies(mine_swift_arm64_objectivec mine_swift_arm64_runtime)

  if(MINE_BUILD_SWIFT_CONCURRENCY OR MINE_BUILD_SWIFTUI OR MINE_BUILD_SWIFT_ARM64_SWIFTUI)
    set(MINE_SWIFT_ARM64_CONCURRENCY_BUILD "${CMAKE_BINARY_DIR}/swift-arm64-concurrency")
    set(MINE_SWIFT_ARM64_CONCURRENCY "${MINE_ARM64_RUNTIME}/usr/lib/swift/libswift_Concurrency.dylib")
    add_custom_command(OUTPUT "${MINE_SWIFT_ARM64_CONCURRENCY_BUILD}/build-record.json"
        "${MINE_SWIFT_ARM64_CONCURRENCY}" "${MINE_SWIFT_ARM64_BUILD}/resource/macosx/_Concurrency.swiftmodule"
      COMMAND "${Python3_EXECUTABLE}" "${CMAKE_SOURCE_DIR}/tools/build_swiftui_hosting.py" concurrency
        --build "${MINE_SWIFT_ARM64_CONCURRENCY_BUILD}" ${MINE_SWIFT_ARM64_ARGS}
        --clang "${MINE_ARM64_CLANG}" --resource-dir "${MINE_GUEST_RESOURCE_DIR}"
        --libcxx-source "${MINE_LIBCXX_SOURCE}" --libcxxabi-source "${MINE_LIBCXXABI_SOURCE}"
      DEPENDS "${MINE_SWIFT_ARM64_BUILD}/build-record.json" "${MINE_SWIFT_ARM64_CORE}"
        "${MINE_SWIFT_ARM64_OBJC_BUILD}/ObjectiveC-record.json"
        tools/build_swiftui_hosting.py tools/build_swift_runtime.py third_party/swiftui-hosting.lock.json
        third_party/patches/swift-concurrency-actor.patch src/runtime/swift/DispatchExecutor.cpp
        src/runtime/swift/ConcurrencyPlatform.h src/runtime/swift/include/swift/Runtime/VoucherShims.h VERBATIM)
    add_custom_target(mine_swift_arm64_concurrency ALL DEPENDS
      "${MINE_SWIFT_ARM64_CONCURRENCY_BUILD}/build-record.json" "${MINE_SWIFT_ARM64_CONCURRENCY}"
      "${MINE_SWIFT_ARM64_BUILD}/resource/macosx/_Concurrency.swiftmodule")
    # Serialize the frontends; Native/guest compilation can retain its own jobs.
    add_dependencies(mine_swift_arm64_concurrency mine_swift_arm64_objectivec)
    install(FILES "${MINE_SWIFT_ARM64_CONCURRENCY_BUILD}/build-record.json"
      "${MINE_SWIFT_ARM64_CONCURRENCY_BUILD}/commands.json"
      DESTINATION share/mine/upstream/swift/arm64/concurrency COMPONENT SwiftRuntime)
  endif()
  if(MINE_BUILD_SWIFT_FOUNDATION AND MINE_BUILD_SWIFT_ARM64_FOUNDATION)
    file(GLOB MINE_SWIFT_ARM64_COREGRAPHICS_SOURCES CONFIGURE_DEPENDS
      "${CMAKE_SOURCE_DIR}/src/frameworks/CoreGraphics/Swift/*.swift")
    file(GLOB MINE_SWIFT_ARM64_FOUNDATION_SOURCES CONFIGURE_DEPENDS
      "${CMAKE_SOURCE_DIR}/src/frameworks/Foundation/Swift/*.swift")
    set(MINE_SWIFT_ARM64_COREGRAPHICS "${MINE_ARM64_RUNTIME}/System/Library/Frameworks/CoreGraphics.framework/Versions/A/CoreGraphics")
    set(MINE_SWIFT_ARM64_COREGRAPHICS_MODULE "${MINE_SWIFT_ARM64_BUILD}/resource/macosx/CoreGraphics.swiftmodule")
    set(MINE_SWIFT_ARM64_COREGRAPHICS_ALIAS "${MINE_ARM64_RUNTIME}/usr/lib/swift/libswiftCoreGraphics.dylib")
    add_custom_command(OUTPUT "${MINE_SWIFT_ARM64_FOUNDATION_BUILD}/coregraphics-record.json"
        "${MINE_SWIFT_ARM64_COREGRAPHICS}" "${MINE_SWIFT_ARM64_COREGRAPHICS_MODULE}" "${MINE_SWIFT_ARM64_COREGRAPHICS_ALIAS}"
      COMMAND "${Python3_EXECUTABLE}" "${CMAKE_SOURCE_DIR}/tools/build_swift_foundation.py" coregraphics
        --build "${MINE_SWIFT_ARM64_FOUNDATION_BUILD}" ${MINE_SWIFT_ARM64_ARGS} --arch arm64
      DEPENDS "${MINE_SWIFT_ARM64_BUILD}/build-record.json" "${MINE_SWIFT_ARM64_CORE}"
        "${MINE_SWIFT_ARM64_FOUNDATION_BOOTSTRAP}" "${MINE_ARM64_BUILD_MANIFEST}"
        ${MINE_ARM64_SWIFT_BOOTSTRAP} tools/build_swift_foundation.py
        tools/build_swift_runtime.py third_party/swift-coregraphics.lock.json
        ${MINE_SWIFT_ARM64_COREGRAPHICS_SOURCES} sdk/include/module.modulemap VERBATIM)
    add_custom_target(mine_swift_arm64_coregraphics ALL DEPENDS
      "${MINE_SWIFT_ARM64_FOUNDATION_BUILD}/coregraphics-record.json"
      "${MINE_SWIFT_ARM64_COREGRAPHICS}" "${MINE_SWIFT_ARM64_COREGRAPHICS_MODULE}" "${MINE_SWIFT_ARM64_COREGRAPHICS_ALIAS}")
    if(TARGET mine_swift_arm64_concurrency)
      add_dependencies(mine_swift_arm64_coregraphics mine_swift_arm64_concurrency)
    else()
      add_dependencies(mine_swift_arm64_coregraphics mine_swift_arm64_objectivec)
    endif()
    set(MINE_SWIFT_ARM64_FOUNDATION_COMBINE_ARGS)
    set(MINE_SWIFT_ARM64_FOUNDATION_COMBINE_DEPENDS)
    set(MINE_SWIFT_ARM64_FOUNDATION_COMBINE_TARGET)
    include(cmake/swift_arm64_sdk.cmake)
    set(MINE_SWIFT_ARM64_FOUNDATION "${MINE_ARM64_RUNTIME}/System/Library/Frameworks/Foundation.framework/Versions/C/Foundation")
    set(MINE_SWIFT_ARM64_FOUNDATION_MODULE "${MINE_SWIFT_ARM64_BUILD}/resource/macosx/Foundation.swiftmodule")
    set(MINE_SWIFT_ARM64_FOUNDATION_ALIAS "${MINE_ARM64_RUNTIME}/usr/lib/swift/libswiftFoundation.dylib")
    set(arm_foundation_concurrency_args)
    set(arm_foundation_concurrency_depends)
    if(TARGET mine_swift_arm64_concurrency)
      set(arm_foundation_concurrency_args --with-concurrency)
      set(arm_foundation_concurrency_depends "${MINE_SWIFT_ARM64_CONCURRENCY}"
        "${MINE_SWIFT_ARM64_BUILD}/resource/macosx/_Concurrency.swiftmodule")
    endif()
    # Foundation imports Combine only after the actual source provider exists.
    add_custom_command(OUTPUT "${MINE_SWIFT_ARM64_FOUNDATION_BUILD}/final-record.json"
        "${MINE_SWIFT_ARM64_FOUNDATION}" "${MINE_SWIFT_ARM64_FOUNDATION_MODULE}"
        "${MINE_SWIFT_ARM64_BUILD}/resource/macosx/_FoundationCollections.swiftmodule"
        "${MINE_SWIFT_ARM64_FOUNDATION_ALIAS}"
      COMMAND "${Python3_EXECUTABLE}" "${CMAKE_SOURCE_DIR}/tools/build_swift_foundation.py" final
        --build "${MINE_SWIFT_ARM64_FOUNDATION_BUILD}" ${MINE_SWIFT_ARM64_ARGS} --arch arm64
        ${MINE_SWIFT_ARM64_FOUNDATION_COMBINE_ARGS} ${arm_foundation_concurrency_args}
      DEPENDS "${MINE_SWIFT_ARM64_BUILD}/build-record.json" "${MINE_SWIFT_ARM64_CORE}"
        "${MINE_SWIFT_ARM64_FOUNDATION_BOOTSTRAP}" tools/build_swift_foundation.py
        tools/build_swift_runtime.py "${MINE_SWIFT_ARM64_FOUNDATION_BUILD}/coregraphics-record.json"
        "${MINE_SWIFT_ARM64_COREGRAPHICS}" "${MINE_SWIFT_ARM64_COREGRAPHICS_MODULE}"
        "${MINE_SWIFT_ARM64_OBJC_BUILD}/ObjectiveC-record.json" "${MINE_SWIFT_ARM64_OBJC}"
        "${MINE_SWIFT_ARM64_BUILD}/resource/macosx/ObjectiveC.swiftmodule"
        "${MINE_SWIFT_ARM64_DARWIN_IMAGE}" "${MINE_SWIFT_ARM64_DARWIN_MODULE}"
        "${MINE_ARM64_RUNTIME}/usr/lib/swift/libswift_StringProcessing.dylib"
        "${MINE_SWIFT_ARM64_BUILD}/resource/macosx/_StringProcessing.swiftmodule"
        "${MINE_SWIFT_ARM64_BUILD}/resource/macosx/_RegexParser.swiftmodule"
        ${MINE_SWIFT_ARM64_FOUNDATION_COMBINE_DEPENDS} ${arm_foundation_concurrency_depends}
        third_party/swift-foundation.lock.json ${MINE_SWIFT_ARM64_FOUNDATION_SOURCES}
        third_party/patches/swift-foundation-attributed-string.patch third_party/patches/swift-foundation-sort-order.patch
        third_party/licenses/Swift-Collections.txt
        tools/fetch_sources.py sdk/include/module.modulemap sdk/include/Foundation/NSAttributedString.h
        sdk/include/Foundation/NSNotification.h sdk/include/Foundation/NSLocale.h VERBATIM)
    add_custom_target(mine_swift_arm64_foundation ALL DEPENDS
      "${MINE_SWIFT_ARM64_FOUNDATION_BUILD}/final-record.json"
      "${MINE_SWIFT_ARM64_FOUNDATION}" "${MINE_SWIFT_ARM64_FOUNDATION_MODULE}"
      "${MINE_SWIFT_ARM64_BUILD}/resource/macosx/_FoundationCollections.swiftmodule"
      "${MINE_SWIFT_ARM64_FOUNDATION_ALIAS}")
    add_dependencies(mine_swift_arm64_foundation mine_swift_arm64_coregraphics mine_swift_arm64_objectivec
      mine_swift_arm64_darwin ${MINE_SWIFT_ARM64_FOUNDATION_COMBINE_TARGET})
    include(cmake/swift_arm64_frameworks.cmake)
    include(cmake/swift_arm64_developer_tools_support.cmake)
    install(FILES "${MINE_SWIFT_ARM64_FOUNDATION_BOOTSTRAP}"
      DESTINATION share/mine/upstream/swift/arm64/foundation COMPONENT SwiftRuntime)
    foreach(phase IN ITEMS coregraphics final)
      install(FILES "${MINE_SWIFT_ARM64_FOUNDATION_BUILD}/${phase}-record.json"
        "${MINE_SWIFT_ARM64_FOUNDATION_BUILD}/${phase}-commands.json"
        DESTINATION share/mine/upstream/swift/arm64/foundation COMPONENT SwiftRuntime)
    endforeach()
    install(FILES third_party/swift-foundation.lock.json third_party/swift-coregraphics.lock.json
      third_party/patches/swift-foundation-attributed-string.patch third_party/patches/swift-foundation-sort-order.patch
      DESTINATION share/mine/upstream/swift/arm64/foundation COMPONENT SwiftRuntime)
    install(FILES "${CMAKE_BINARY_DIR}/arm64-objects/libArmHost.tbd"
      DESTINATION share/mine/sdk/lib/arm64 COMPONENT SwiftRuntime)
  endif()
  include(cmake/swift_arm64_overlays.cmake)
  if(TARGET mine_swift_arm64_foundation)
    add_dependencies(mine_swift_arm64_foundation mine_swift_arm64_stringprocessing)
  endif()
  if(MINE_BUILD_SWIFT_ARM64_SWIFTUI)
    include(cmake/swift_arm64_hosting.cmake)
  endif()
  install(DIRECTORY "${MINE_SWIFT_ARM64_BUILD}/resource/"
    DESTINATION share/mine/swift/arm64 COMPONENT SwiftRuntime)
  install(FILES "${MINE_SWIFT_ARM64_BUILD}/build-record.json" "${MINE_SWIFT_ARM64_BUILD}/commands.json"
    DESTINATION share/mine/upstream/swift/arm64 COMPONENT SwiftRuntime)
  install(FILES "${MINE_SWIFT_ARM64_OBJC_BUILD}/ObjectiveC-record.json"
    "${MINE_SWIFT_ARM64_OBJC_BUILD}/ObjectiveC-commands.json"
    DESTINATION share/mine/upstream/swift/arm64/objectivec COMPONENT SwiftRuntime)
endif()
