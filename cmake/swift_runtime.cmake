# SPDX-License-Identifier: MIT
option(MINE_BUILD_SWIFT_RUNTIME "Build the official source-based Darwin Swift core" OFF)
option(MINE_BUILD_SWIFT_CONCURRENCY "Build the locked official Swift concurrency runtime" OFF)
if(MINE_BUILD_SWIFT_FOUNDATION AND NOT MINE_BUILD_SWIFT_RUNTIME)
  message(FATAL_ERROR "MINE_BUILD_SWIFT_FOUNDATION requires MINE_BUILD_SWIFT_RUNTIME=ON")
endif()
if(MINE_BUILD_SWIFT_RUNTIME)
  set(MINE_SWIFT_SOURCE_ARCHIVE "${CMAKE_SOURCE_DIR}/.cache/downloads/swift-6.0.3-RELEASE.tar.gz"
    CACHE FILEPATH "Locked official Swift source archive (offline)")
  set(MINE_SWIFT_HOST_ARCHIVE "${CMAKE_SOURCE_DIR}/.cache/downloads/swift-6.0.3-RELEASE-ubuntu22.04.tar.gz"
    CACHE FILEPATH "Locked official Linux host compiler archive; never installed in guest")
  # The large host archive may be discarded after extraction on
  # disk-constrained machines; the extracted frontend keeps the locked
  # identity through tools/build_swift_runtime.py's frontend_sha256 check.
  set(MINE_SWIFT_HOST_TOOLCHAIN_DIR "${CMAKE_BINARY_DIR}/swift-runtime/host/swift-6.0.3-RELEASE-ubuntu22.04")
  if(NOT EXISTS "${MINE_SWIFT_SOURCE_ARCHIVE}")
    message(FATAL_ERROR "Offline Swift cache missing MINE_SWIFT_SOURCE_ARCHIVE: ${MINE_SWIFT_SOURCE_ARCHIVE}. Run tools/fetch_swift_runtime.py --download explicitly.")
  endif()
  if(NOT EXISTS "${MINE_SWIFT_HOST_ARCHIVE}" AND NOT EXISTS "${MINE_SWIFT_HOST_TOOLCHAIN_DIR}/usr/bin/swift-frontend")
    message(FATAL_ERROR "Offline Swift cache missing MINE_SWIFT_HOST_ARCHIVE: ${MINE_SWIFT_HOST_ARCHIVE} and no extracted host toolchain under ${MINE_SWIFT_HOST_TOOLCHAIN_DIR}. Run tools/fetch_swift_runtime.py --download explicitly.")
  endif()
  if(EXISTS "${MINE_SWIFT_HOST_ARCHIVE}")
    set(MINE_SWIFT_HOST_IDENTITY "${MINE_SWIFT_HOST_ARCHIVE}")
  else()
    set(MINE_SWIFT_HOST_IDENTITY "${MINE_SWIFT_HOST_TOOLCHAIN_DIR}/usr/bin/swift-frontend")
  endif()
  set(MINE_SWIFT_BUILD "${CMAKE_BINARY_DIR}/swift-runtime")
  set(MINE_SWIFT_RUNTIME "${CMAKE_BINARY_DIR}/runtime/usr/lib/swift/libswiftCore.dylib")
  set(MINE_SWIFT_LINK_ARGS)
  set(MINE_SWIFT_LINK_DEPENDS)
  if(MINE_BUILD_SWIFT_FOUNDATION)
    set(MINE_SWIFT_FOUNDATION_BUILD "${CMAKE_BINARY_DIR}/swift-foundation")
    set(MINE_SWIFT_FOUNDATION_BOOTSTRAP "${MINE_SWIFT_FOUNDATION_BUILD}/bootstrap-record.json")
    add_custom_command(OUTPUT "${MINE_SWIFT_FOUNDATION_BOOTSTRAP}"
      COMMAND "${Python3_EXECUTABLE}" "${CMAKE_SOURCE_DIR}/tools/build_swift_foundation.py" bootstrap
        --root "${CMAKE_SOURCE_DIR}" --build "${MINE_SWIFT_FOUNDATION_BUILD}"
        --guest-build "${CMAKE_BINARY_DIR}" --swift-build "${MINE_SWIFT_BUILD}"
        --runtime "${CMAKE_BINARY_DIR}/runtime" --linker "${MINE_GUEST_LD}"
      DEPENDS "${CMAKE_BINARY_DIR}/guest.stamp" ${MINE_GUEST_SWIFT_BOOTSTRAP} tools/build_swift_foundation.py VERBATIM)
    set(MINE_SWIFT_LINK_ARGS --link-runtime "${MINE_SWIFT_FOUNDATION_BUILD}/bootstrap-runtime")
    set(MINE_SWIFT_LINK_DEPENDS "${MINE_SWIFT_FOUNDATION_BOOTSTRAP}")
  endif()
  add_custom_command(OUTPUT "${MINE_SWIFT_BUILD}/build-record.json" "${MINE_SWIFT_RUNTIME}"
    COMMAND "${Python3_EXECUTABLE}" "${CMAKE_SOURCE_DIR}/tools/build_swift_runtime.py"
      --root "${CMAKE_SOURCE_DIR}" --build "${MINE_SWIFT_BUILD}"
      --guest-build "${CMAKE_BINARY_DIR}" --runtime "${CMAKE_BINARY_DIR}/runtime"
      --clang "${MINE_GUEST_CLANG}" --linker "${MINE_GUEST_LD}" --resource-dir "${MINE_GUEST_RESOURCE_DIR}"
      --libcxx-source "${MINE_LIBCXX_SOURCE}" --libcxxabi-source "${MINE_LIBCXXABI_SOURCE}"
      --compiler-rt-source "${MINE_COMPILER_RT_SOURCE}" --math-source "${MINE_MATH_SOURCE}"
      --blocks-source "${MINE_BLOCKS_SOURCE}"
      --swift-source-archive "${MINE_SWIFT_SOURCE_ARCHIVE}" --host-toolchain-archive "${MINE_SWIFT_HOST_ARCHIVE}"
      ${MINE_SWIFT_LINK_ARGS}
    DEPENDS "${CMAKE_BINARY_DIR}/guest.stamp" ${MINE_SWIFT_LINK_DEPENDS}
      tools/build_swift_runtime.py tools/build_guest.py third_party/swift-runtime.lock.json third_party/recipes/swift-runtime.json
      src/runtime/swift/mine_swift_platform.c "${MINE_SWIFT_SOURCE_ARCHIVE}" "${MINE_SWIFT_HOST_IDENTITY}"
      "${MINE_GUEST_CLANG}" "${MINE_GUEST_LD}"
    VERBATIM)
  add_custom_target(mine_swift_runtime ALL DEPENDS "${MINE_SWIFT_BUILD}/build-record.json" "${MINE_SWIFT_RUNTIME}")
  add_dependencies(mine_swift_runtime mine_guest)
  include(cmake/swift_combine.cmake)
  include(cmake/swift_combine_subset.cmake)
  include(cmake/swift_errno.cmake)
  include(cmake/swift_darwin.cmake)
  include(cmake/swift_accelerate.cmake)
  include(cmake/swift_objectivec.cmake)
  include(cmake/swift_corefoundation.cmake)
  include(cmake/swift_force_load.cmake)
  if(MINE_BUILD_SWIFT_FOUNDATION)
    set(MINE_SWIFT_COREGRAPHICS_RUNTIME "${CMAKE_BINARY_DIR}/runtime/System/Library/Frameworks/CoreGraphics.framework/Versions/A/CoreGraphics")
    set(MINE_SWIFT_COREGRAPHICS_MODULE "${MINE_SWIFT_BUILD}/resource/macosx/CoreGraphics.swiftmodule")
    set(MINE_SWIFT_COREGRAPHICS_ALIAS "${CMAKE_BINARY_DIR}/runtime/usr/lib/swift/libswiftCoreGraphics.dylib")
    file(GLOB MINE_SWIFT_COREGRAPHICS_SOURCES CONFIGURE_DEPENDS
      "${CMAKE_SOURCE_DIR}/src/frameworks/CoreGraphics/Swift/*.swift")
    add_custom_command(OUTPUT "${MINE_SWIFT_FOUNDATION_BUILD}/coregraphics-record.json"
        "${MINE_SWIFT_COREGRAPHICS_RUNTIME}" "${MINE_SWIFT_COREGRAPHICS_MODULE}" "${MINE_SWIFT_COREGRAPHICS_ALIAS}"
      COMMAND "${Python3_EXECUTABLE}" "${CMAKE_SOURCE_DIR}/tools/build_swift_foundation.py" coregraphics
        --root "${CMAKE_SOURCE_DIR}" --build "${MINE_SWIFT_FOUNDATION_BUILD}"
        --guest-build "${CMAKE_BINARY_DIR}" --swift-build "${MINE_SWIFT_BUILD}"
        --runtime "${CMAKE_BINARY_DIR}/runtime" --linker "${MINE_GUEST_LD}"
      DEPENDS "${MINE_SWIFT_BUILD}/build-record.json" "${MINE_SWIFT_RUNTIME}"
        "${MINE_SWIFT_FOUNDATION_BOOTSTRAP}" tools/build_swift_foundation.py
        third_party/swift-coregraphics.lock.json ${MINE_SWIFT_COREGRAPHICS_SOURCES}
        sdk/include/module.modulemap VERBATIM)
    add_custom_target(mine_swift_coregraphics ALL DEPENDS
      "${MINE_SWIFT_FOUNDATION_BUILD}/coregraphics-record.json"
      "${MINE_SWIFT_COREGRAPHICS_RUNTIME}" "${MINE_SWIFT_COREGRAPHICS_MODULE}" "${MINE_SWIFT_COREGRAPHICS_ALIAS}")
    add_dependencies(mine_swift_coregraphics mine_swift_runtime)
    file(GLOB MINE_SWIFT_FOUNDATION_SOURCES CONFIGURE_DEPENDS
      "${CMAKE_SOURCE_DIR}/src/frameworks/Foundation/Swift/*.swift")
    set(MINE_SWIFT_FOUNDATION_RUNTIME "${CMAKE_BINARY_DIR}/runtime/System/Library/Frameworks/Foundation.framework/Versions/C/Foundation")
    set(MINE_SWIFT_FOUNDATION_MODULE "${MINE_SWIFT_BUILD}/resource/macosx/Foundation.swiftmodule")
    if(MINE_BUILD_SWIFT_COMBINE)
      set(MINE_FOUNDATION_COMBINE_DEPENDS "${MINE_SWIFT_COMBINE_RUNTIME}" "${MINE_SWIFT_COMBINE_MODULE}")
      set(MINE_FOUNDATION_COMBINE_TARGET mine_swift_combine)
    else()
      set(MINE_FOUNDATION_COMBINE_DEPENDS "${MINE_SWIFT_COMBINE_SUBSET_IMAGE}" "${MINE_SWIFT_COMBINE_SUBSET_MODULE}")
      set(MINE_FOUNDATION_COMBINE_TARGET mine_swift_combine_subset)
    endif()
    set(foundation_concurrency_args)
    set(foundation_concurrency_depends)
    if(MINE_BUILD_SWIFT_CONCURRENCY OR MINE_BUILD_SWIFTUI)
      set(foundation_concurrency_args --with-concurrency)
      set(foundation_concurrency_depends
        "${CMAKE_BINARY_DIR}/runtime/usr/lib/swift/libswift_Concurrency.dylib"
        "${MINE_SWIFT_BUILD}/resource/macosx/_Concurrency.swiftmodule")
    endif()
    add_custom_command(OUTPUT "${MINE_SWIFT_FOUNDATION_BUILD}/final-record.json"
        "${MINE_SWIFT_FOUNDATION_RUNTIME}" "${MINE_SWIFT_FOUNDATION_MODULE}"
        "${MINE_SWIFT_BUILD}/resource/macosx/_FoundationCollections.swiftmodule"
        "${CMAKE_BINARY_DIR}/runtime/usr/lib/swift/libswiftFoundation.dylib"
      COMMAND "${Python3_EXECUTABLE}" "${CMAKE_SOURCE_DIR}/tools/build_swift_foundation.py" final
        --root "${CMAKE_SOURCE_DIR}" --build "${MINE_SWIFT_FOUNDATION_BUILD}"
        --guest-build "${CMAKE_BINARY_DIR}" --swift-build "${MINE_SWIFT_BUILD}"
        --runtime "${CMAKE_BINARY_DIR}/runtime" --linker "${MINE_GUEST_LD}" --with-combine ${foundation_concurrency_args}
      DEPENDS "${MINE_SWIFT_BUILD}/build-record.json" "${MINE_SWIFT_RUNTIME}"
        "${MINE_SWIFT_FOUNDATION_BOOTSTRAP}" tools/build_swift_foundation.py
        "${MINE_SWIFT_FOUNDATION_BUILD}/coregraphics-record.json"
        "${MINE_SWIFT_COREGRAPHICS_RUNTIME}" "${MINE_SWIFT_COREGRAPHICS_MODULE}"
        "${MINE_SWIFT_OVERLAYS_BUILD}/ObjectiveC-record.json"
        "${MINE_SWIFT_OBJECTIVEC_RUNTIME}" "${MINE_SWIFT_OBJECTIVEC_MODULE}"
        "${MINE_SWIFT_DARWIN_RUNTIME}" "${MINE_SWIFT_DARWIN_MODULE}"
        "${CMAKE_BINARY_DIR}/runtime/usr/lib/swift/libswift_StringProcessing.dylib"
        "${MINE_SWIFT_BUILD}/resource/macosx/_StringProcessing.swiftmodule"
        "${MINE_SWIFT_BUILD}/resource/macosx/_RegexParser.swiftmodule"
        third_party/swift-foundation.lock.json ${MINE_SWIFT_FOUNDATION_SOURCES} ${MINE_FOUNDATION_COMBINE_DEPENDS}
        ${foundation_concurrency_depends}
        third_party/patches/swift-foundation-attributed-string.patch third_party/patches/swift-foundation-sort-order.patch
        third_party/licenses/Swift-Collections.txt
        tools/fetch_sources.py sdk/include/module.modulemap sdk/include/Foundation/NSAttributedString.h
        sdk/include/Foundation/Foundation.h sdk/include/Foundation/NSArray.h sdk/include/Foundation/NSDictionary.h
        sdk/include/Foundation/NSNotification.h sdk/include/Foundation/NSLocale.h
        sdk/include/Foundation/NSSet.h sdk/include/Foundation/NSOrderedSet.h VERBATIM)
    add_custom_target(mine_swift_foundation ALL DEPENDS
      "${MINE_SWIFT_FOUNDATION_BUILD}/final-record.json"
      "${MINE_SWIFT_FOUNDATION_RUNTIME}" "${MINE_SWIFT_FOUNDATION_MODULE}"
      "${MINE_SWIFT_BUILD}/resource/macosx/_FoundationCollections.swiftmodule"
      "${CMAKE_BINARY_DIR}/runtime/usr/lib/swift/libswiftFoundation.dylib")
    add_dependencies(mine_swift_foundation mine_swift_coregraphics mine_swift_objectivec
      mine_swift_darwin ${MINE_FOUNDATION_COMBINE_TARGET})
    install(FILES "${MINE_SWIFT_FOUNDATION_BUILD}/final-record.json"
      "${MINE_SWIFT_FOUNDATION_BUILD}/final-commands.json" third_party/swift-foundation.lock.json
      third_party/patches/swift-foundation-attributed-string.patch third_party/patches/swift-foundation-sort-order.patch
      DESTINATION share/mine/upstream/swift-foundation COMPONENT SwiftRuntime)
    install(FILES "${MINE_SWIFT_FOUNDATION_BUILD}/coregraphics-record.json"
      "${MINE_SWIFT_FOUNDATION_BUILD}/coregraphics-commands.json" third_party/swift-coregraphics.lock.json
      DESTINATION share/mine/upstream/swift-coregraphics COMPONENT SwiftRuntime)
    # Real generated objc headers support Foundation installed-resource clients.
    file(READ "${CMAKE_SOURCE_DIR}/third_party/recipes/objc4.json" SWIFT_OBJC_RECIPE)
    string(JSON SWIFT_OBJC_HEADER_COUNT LENGTH "${SWIFT_OBJC_RECIPE}" public_headers)
    math(EXPR SWIFT_OBJC_HEADER_LAST "${SWIFT_OBJC_HEADER_COUNT} - 1")
    foreach(INDEX RANGE 0 ${SWIFT_OBJC_HEADER_LAST})
      string(JSON HEADER GET "${SWIFT_OBJC_RECIPE}" public_headers ${INDEX})
      install(FILES "${CMAKE_BINARY_DIR}/objc-headers/objc/${HEADER}"
        DESTINATION share/mine/sdk/include/objc COMPONENT SwiftRuntime)
    endforeach()
    install(FILES "${CMAKE_BINARY_DIR}/guest-objects/libHost.tbd"
      "${CMAKE_BINARY_DIR}/guest-objects/libCrashReporterClient.a"
      DESTINATION share/mine/sdk/lib COMPONENT SwiftRuntime)
  endif()
  # This component installs the source-built guest closure and compiler resources,
  # independently of native video, GPU and GUI executables.
  install(DIRECTORY "${CMAKE_BINARY_DIR}/runtime/" DESTINATION lib/mine/runtime COMPONENT SwiftRuntime
    PATTERN "System/Library/Fonts" EXCLUDE)
  install(DIRECTORY sdk/include/ DESTINATION share/mine/sdk/include COMPONENT SwiftRuntime)
  install(DIRECTORY "${MINE_SWIFT_BUILD}/resource/" DESTINATION share/mine/swift COMPONENT SwiftRuntime)
  install(FILES LICENSE THIRD_PARTY_NOTICES.md DESTINATION share/licenses/mine COMPONENT SwiftRuntime)
  install(DIRECTORY third_party/licenses/ DESTINATION share/licenses/mine/upstream COMPONENT SwiftRuntime)
  install(DIRECTORY "${MINE_SWIFT_BUILD}/licenses/" DESTINATION share/licenses/mine/swift COMPONENT SwiftRuntime)
  install(FILES third_party/swift-runtime.lock.json third_party/recipes/swift-runtime.json
    "${MINE_SWIFT_BUILD}/build-record.json" "${MINE_SWIFT_BUILD}/commands.json"
    DESTINATION share/mine/upstream/swift COMPONENT SwiftRuntime)
endif()
include(cmake/swift_naturallanguage.cmake)

include(cmake/swift_coremedia.cmake)
include(cmake/swift_appkit.cmake)
include(cmake/swift_developer_tools_support.cmake)
include(cmake/swift_swiftui.cmake)
include(cmake/swift_observation.cmake)
include(cmake/swift_applearchive.cmake)
include(cmake/swift_imageplayground.cmake)
include(cmake/swift_os.cmake)
include(cmake/swift_scenekit.cmake)

include(cmake/swift_cryptokit.cmake)
include(cmake/swift_cloudkit.cmake)
include(cmake/swift_coreml.cmake)
include(cmake/swift_coredata.cmake)

include(cmake/swift_dispatch.cmake)

include(cmake/swift_avfoundation.cmake)

include(cmake/swift_stringprocessing.cmake)
if(TARGET mine_swift_foundation)
  add_dependencies(mine_swift_foundation mine_swift_stringprocessing)
endif()

include(cmake/swift_arm64.cmake)

include(cmake/swift_synchronization.cmake)
