# SPDX-License-Identifier: MIT
# Providers use the common builders and the same locked compiler/Core record.
# This file is included after the ARM CoreGraphics target, before Foundation.
function(mine_arm64_overlay module tag lock sources after extra_args)
  set(build "${CMAKE_BINARY_DIR}/swift-arm64-${tag}")
  set(record "${build}/${module}-record.json")
  set(image "${MINE_ARM64_RUNTIME}/usr/lib/swift/libswift${module}.dylib")
  set(interface "${MINE_SWIFT_ARM64_BUILD}/resource/macosx/${module}.swiftmodule")
  set(compatibility_images)
  if(module STREQUAL "Darwin")
    foreach(index RANGE 1 3)
      list(APPEND compatibility_images
        "${MINE_ARM64_RUNTIME}/usr/lib/swift/libswift_DarwinFoundation${index}.dylib")
    endforeach()
  endif()
  add_custom_command(OUTPUT "${record}" "${image}" "${interface}" ${compatibility_images}
    COMMAND "${Python3_EXECUTABLE}" "${CMAKE_SOURCE_DIR}/tools/build_swift_sdk_overlays.py"
      ${module} ${extra_args} --build "${build}" ${MINE_SWIFT_ARM64_ARGS}
      --clang "${MINE_ARM64_CLANG}"
    DEPENDS "${MINE_ARM64_BUILD_MANIFEST}" "${MINE_SWIFT_ARM64_BUILD}/build-record.json"
      "${MINE_SWIFT_ARM64_CORE}" tools/build_swift_sdk_overlays.py tools/build_swift_runtime.py
      "${lock}" ${sources} sdk/include/module.modulemap ${ARGN} VERBATIM)
  add_custom_target(mine_swift_arm64_${tag} ALL DEPENDS "${record}" "${image}" "${interface}" ${compatibility_images})
  add_dependencies(mine_swift_arm64_${tag} ${after})
  install(FILES "${lock}" "${record}" "${build}/${module}-commands.json"
    DESTINATION share/mine/upstream/swift/arm64/${tag} COMPONENT SwiftRuntime)
  string(TOUPPER "${tag}" key)
  set(MINE_SWIFT_ARM64_${key}_BUILD "${build}" PARENT_SCOPE)
  set(MINE_SWIFT_ARM64_${key}_RECORD "${record}" PARENT_SCOPE)
  set(MINE_SWIFT_ARM64_${key}_IMAGE "${image}" PARENT_SCOPE)
  set(MINE_SWIFT_ARM64_${key}_MODULE "${interface}" PARENT_SCOPE)
endfunction()

mine_arm64_overlay(CoreFoundation corefoundation third_party/swift-corefoundation.lock.json
  "src/runtime/swift/CoreFoundation.swift;sdk/include/CoreFoundation/CoreFoundation.h;sdk/include/CoreFoundation/CFBase.h"
  mine_swift_arm64_coregraphics ""
  "${MINE_SWIFT_ARM64_COREGRAPHICS}" "${MINE_SWIFT_ARM64_COREGRAPHICS_MODULE}")
mine_arm64_overlay(_errno errno third_party/swift-errno.lock.json
  "src/runtime/swift/Errno.swift;sdk/include/errno.h;sdk/include/mine/system.h"
  mine_swift_arm64_corefoundation "")
mine_arm64_overlay(Darwin darwin third_party/swift-darwin.lock.json
  "src/runtime/swift/Darwin.swift;sdk/include/MacTypes.h;sdk/include/fcntl.h;sdk/include/unistd.h;sdk/include/stdio.h;sdk/include/math.h;sdk/include/signal.h;sdk/include/time.h;sdk/include/sys/time.h"
  mine_swift_arm64_errno ""
  "${MINE_SWIFT_ARM64_ERRNO_RECORD}" "${MINE_SWIFT_ARM64_ERRNO_IMAGE}" "${MINE_SWIFT_ARM64_ERRNO_MODULE}")

if(MINE_BUILD_SWIFT_ARM64_SDK AND MINE_BUILD_SWIFT_DISPATCH)
  set(MINE_SWIFT_ARM64_DISPATCH_ARGS)
  set(MINE_SWIFT_ARM64_DISPATCH_DEPS)
  if(TARGET mine_swift_arm64_concurrency)
    set(MINE_SWIFT_ARM64_DISPATCH_ARGS --dispatch-concurrency)
    list(APPEND MINE_SWIFT_ARM64_DISPATCH_DEPS
      "${MINE_SWIFT_ARM64_CONCURRENCY_BUILD}/build-record.json"
      "${MINE_SWIFT_ARM64_CONCURRENCY}" "${MINE_SWIFT_ARM64_BUILD}/resource/macosx/_Concurrency.swiftmodule")
  endif()
  if(MINE_BUILD_SWIFT_COMBINE)
    list(APPEND MINE_SWIFT_ARM64_DISPATCH_ARGS --dispatch-combine)
    list(APPEND MINE_SWIFT_ARM64_DISPATCH_DEPS
      "${CMAKE_BINARY_DIR}/swift-arm64-combine/Combine-record.json"
      "${MINE_ARM64_RUNTIME}/System/Library/Frameworks/Combine.framework/Versions/A/Combine"
      "${MINE_SWIFT_ARM64_BUILD}/resource/macosx/Combine.swiftmodule")
  endif()
  file(GLOB MINE_SWIFT_ARM64_DISPATCH_SOURCES CONFIGURE_DEPENDS
    "${CMAKE_SOURCE_DIR}/src/libraries/SwiftDispatch/*.swift")
  mine_arm64_overlay(Dispatch dispatch third_party/swift-dispatch.lock.json
    "${MINE_SWIFT_ARM64_DISPATCH_SOURCES};src/libraries/SwiftDispatch/Dispatch.mm;sdk/include/dispatch/module.modulemap;sdk/include/dispatch/Dispatch.apinotes;sdk/include/MineDispatchOverlayShims.h;sdk/include/sys/qos.h;sdk/include/swift/Runtime/Debug.h"
    mine_swift_arm64_darwin "${MINE_SWIFT_ARM64_DISPATCH_ARGS}"
    "${MINE_SWIFT_ARM64_OBJC_BUILD}/ObjectiveC-record.json" "${MINE_SWIFT_ARM64_OBJC}"
    "${MINE_SWIFT_ARM64_BUILD}/resource/macosx/ObjectiveC.swiftmodule"
    "${MINE_ARM64_RUNTIME}/usr/lib/system/libdispatch.dylib" ${MINE_SWIFT_ARM64_DISPATCH_DEPS})
endif()

if(MINE_BUILD_SWIFT_ARM64_SDK AND MINE_BUILD_SWIFT_COMBINE)
  set(MINE_SWIFT_ARM64_COMBINE_BUILD "${CMAKE_BINARY_DIR}/swift-arm64-combine")
  set(MINE_SWIFT_ARM64_COMBINE_RECORD "${MINE_SWIFT_ARM64_COMBINE_BUILD}/Combine-record.json")
  set(MINE_SWIFT_ARM64_COMBINE_IMAGE "${MINE_ARM64_RUNTIME}/System/Library/Frameworks/Combine.framework/Versions/A/Combine")
  set(MINE_SWIFT_ARM64_COMBINE_MODULE "${MINE_SWIFT_ARM64_BUILD}/resource/macosx/Combine.swiftmodule")
  add_custom_command(OUTPUT "${MINE_SWIFT_ARM64_COMBINE_RECORD}"
      "${MINE_SWIFT_ARM64_COMBINE_IMAGE}" "${MINE_SWIFT_ARM64_COMBINE_MODULE}"
    COMMAND "${Python3_EXECUTABLE}" "${CMAKE_SOURCE_DIR}/tools/build_swift_combine.py"
      --build "${MINE_SWIFT_ARM64_COMBINE_BUILD}" ${MINE_SWIFT_ARM64_ARGS}
      --clang "${MINE_ARM64_CLANG}" --resource-dir "${MINE_GUEST_RESOURCE_DIR}"
      --libcxx-source "${MINE_LIBCXX_SOURCE}" --libcxxabi-source "${MINE_LIBCXXABI_SOURCE}"
      --archive "${MINE_OPENCOMBINE_SOURCE_ARCHIVE}"
    DEPENDS "${MINE_ARM64_BUILD_MANIFEST}" "${MINE_SWIFT_ARM64_BUILD}/build-record.json"
      "${MINE_SWIFT_ARM64_CORE}" "${MINE_ARM64_CXX}" "${MINE_ARM64_OBJC}"
      tools/build_swift_combine.py tools/build_swift_runtime.py third_party/opencombine.lock.json
      third_party/patches/opencombine-demand-clamp.patch "${MINE_OPENCOMBINE_SOURCE_ARCHIVE}"
      sdk/include/os/lock.h sdk/include/signal.h src/system/raise.c VERBATIM)
  add_custom_target(mine_swift_arm64_combine ALL DEPENDS "${MINE_SWIFT_ARM64_COMBINE_RECORD}"
    "${MINE_SWIFT_ARM64_COMBINE_IMAGE}" "${MINE_SWIFT_ARM64_COMBINE_MODULE}")
  add_dependencies(mine_swift_arm64_combine mine_swift_arm64_darwin)
  if(TARGET mine_swift_arm64_dispatch)
    add_dependencies(mine_swift_arm64_dispatch mine_swift_arm64_combine)
  endif()
  set(MINE_SWIFT_ARM64_FOUNDATION_COMBINE_ARGS --with-combine)
  set(MINE_SWIFT_ARM64_FOUNDATION_COMBINE_DEPENDS
    "${MINE_SWIFT_ARM64_COMBINE_RECORD}" "${MINE_SWIFT_ARM64_COMBINE_IMAGE}" "${MINE_SWIFT_ARM64_COMBINE_MODULE}")
  set(MINE_SWIFT_ARM64_FOUNDATION_COMBINE_TARGET mine_swift_arm64_combine)
  install(FILES third_party/opencombine.lock.json "${MINE_SWIFT_ARM64_COMBINE_RECORD}"
    "${MINE_SWIFT_ARM64_COMBINE_BUILD}/Combine-commands.json"
    DESTINATION share/mine/upstream/swift/arm64/combine COMPONENT SwiftRuntime)
endif()
