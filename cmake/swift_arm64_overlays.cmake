# SPDX-License-Identifier: MIT

function(mine_arm64_swift_overlay tag)
  cmake_parse_arguments(OVERLAY "FRAMEWORK" "BUILDER;RECORD;COMMANDS;LOCK" "MODULES;ARGS;DEPENDS;TARGETS;EXTRA_OUTPUTS" ${ARGN})
  set(build "${CMAKE_BINARY_DIR}/swift-arm64-${tag}")
  set(record "${build}/${OVERLAY_RECORD}")
  set(images ${OVERLAY_EXTRA_OUTPUTS})
  set(interfaces)
  foreach(module IN LISTS OVERLAY_MODULES)
    if(OVERLAY_FRAMEWORK)
      list(APPEND images "${MINE_ARM64_RUNTIME}/System/Library/Frameworks/${module}.framework/Versions/A/${module}")
    else()
      list(APPEND images "${MINE_ARM64_RUNTIME}/usr/lib/swift/libswift${module}.dylib")
    endif()
    list(APPEND interfaces "${MINE_SWIFT_ARM64_BUILD}/resource/macosx/${module}.swiftmodule")
  endforeach()
  add_custom_command(OUTPUT "${record}" ${images} ${interfaces}
    COMMAND "${Python3_EXECUTABLE}" "${CMAKE_SOURCE_DIR}/${OVERLAY_BUILDER}"
      --build "${build}" ${MINE_SWIFT_ARM64_ARGS} ${OVERLAY_ARGS}
    DEPENDS "${MINE_ARM64_BUILD_MANIFEST}" "${MINE_ARM64_LIBSYSTEM}"
      "${MINE_SWIFT_ARM64_BUILD}/build-record.json" "${MINE_SWIFT_ARM64_CORE}"
      "${OVERLAY_BUILDER}" tools/build_swift_runtime.py tools/guest_versions.py
      "${OVERLAY_LOCK}" sdk/include/module.modulemap ${OVERLAY_DEPENDS} VERBATIM)
  add_custom_target(mine_swift_arm64_${tag} ALL DEPENDS "${record}" ${images} ${interfaces})
  add_dependencies(mine_swift_arm64_${tag} mine_swift_arm64_runtime ${OVERLAY_TARGETS})
  install(FILES "${OVERLAY_LOCK}" "${record}" "${build}/${OVERLAY_COMMANDS}"
    DESTINATION share/mine/upstream/swift/arm64/${tag} COMPONENT SwiftRuntime)
endfunction()

mine_arm64_swift_overlay(stringprocessing
  BUILDER tools/build_swift_stringprocessing.py RECORD build-record.json COMMANDS commands.json
  LOCK third_party/swift-stringprocessing.lock.json MODULES _RegexParser _StringProcessing RegexBuilder
  ARGS --clang "${MINE_ARM64_CLANG}"
  DEPENDS "${MINE_ARM64_OBJC}" "${MINE_SWIFT_ARM64_BUILD}/resource/macosx/Swift.swiftmodule"
    tools/fetch_sources.py third_party/licenses/swift-LICENSE.txt)

if(TARGET mine_swift_arm64_concurrency)
  mine_arm64_swift_overlay(observation
    BUILDER tools/build_swift_observation.py RECORD build-record.json COMMANDS commands.json
    LOCK third_party/swift-observation.lock.json MODULES Observation
    ARGS --clang "${MINE_ARM64_CLANG}" --resource-dir "${MINE_GUEST_RESOURCE_DIR}"
      --libcxx-source "${MINE_LIBCXX_SOURCE}" --libcxxabi-source "${MINE_LIBCXXABI_SOURCE}"
      --concurrency-build "${MINE_SWIFT_ARM64_CONCURRENCY_BUILD}"
    DEPENDS "${MINE_ARM64_OBJC}" "${MINE_ARM64_CXX}" "${MINE_ARM64_DISPATCH}" "${MINE_ARM64_BLOCKS}"
      third_party/swift-observation/Observations.swift
      "${MINE_SWIFT_ARM64_CONCURRENCY_BUILD}/build-record.json"
      "${MINE_SWIFT_ARM64_CONCURRENCY}" "${MINE_SWIFT_ARM64_BUILD}/resource/macosx/_Concurrency.swiftmodule"
      third_party/swift-runtime.lock.json
    TARGETS mine_swift_arm64_concurrency)
endif()

if(MINE_BUILD_SWIFT_COREMEDIA)
  mine_arm64_swift_overlay(coremedia
    BUILDER tools/build_swift_coremedia.py RECORD CoreMedia-record.json COMMANDS CoreMedia-commands.json
    LOCK third_party/swift-coremedia.lock.json MODULES CoreMedia
    ARGS --clang "${MINE_ARM64_CLANG}"
    DEPENDS "${MINE_ARM64_RUNTIME}/System/Library/Frameworks/CoreMedia.framework/Versions/A/CoreMedia"
      src/frameworks/CoreMedia/Swift/CMTime.swift src/frameworks/CoreMedia/Swift/CMTimeRange.swift
      third_party/licenses/swift-LICENSE.txt)
endif()

if(TARGET mine_swift_arm64_foundation)
  set(arm_foundation_inputs "${MINE_SWIFT_ARM64_FOUNDATION_BUILD}/final-record.json"
    "${MINE_SWIFT_ARM64_FOUNDATION}" "${MINE_SWIFT_ARM64_FOUNDATION_MODULE}"
    "${MINE_SWIFT_ARM64_FOUNDATION_ALIAS}")

  if(MINE_BUILD_SWIFT_UNIFORMTYPEIDENTIFIERS)
    mine_arm64_swift_overlay(uniformtypeidentifiers
      BUILDER tools/build_swift_sdk_overlays.py RECORD UniformTypeIdentifiers-record.json
      COMMANDS UniformTypeIdentifiers-commands.json LOCK third_party/swift-uniformtypeidentifiers.lock.json
      MODULES UniformTypeIdentifiers
      ARGS UniformTypeIdentifiers --clang "${MINE_ARM64_CLANG}"
        --foundation-build "${MINE_SWIFT_ARM64_FOUNDATION_BUILD}"
      DEPENDS ${arm_foundation_inputs} "${MINE_SWIFT_ARM64_OBJC}"
        "${MINE_SWIFT_ARM64_BUILD}/resource/macosx/ObjectiveC.swiftmodule"
        "${MINE_ARM64_RUNTIME}/System/Library/Frameworks/UniformTypeIdentifiers.framework/Versions/A/UniformTypeIdentifiers"
        src/frameworks/CoreServices/UTType.m src/frameworks/UniformTypeIdentifiers/UTType.m
        src/frameworks/UniformTypeIdentifiers/Swift/UTType.swift
        sdk/include/UniformTypeIdentifiers/UniformTypeIdentifiers.h
      TARGETS mine_swift_arm64_foundation mine_swift_arm64_objectivec)
    if(TARGET mine_swift_arm64_combine AND TARGET mine_swift_arm64_concurrency)
      mine_arm64_swift_overlay(coretransferable FRAMEWORK
        BUILDER tools/build_swift_sdk_overlays.py RECORD CoreTransferable-record.json
        COMMANDS CoreTransferable-commands.json LOCK third_party/swift-coretransferable.lock.json
        MODULES CoreTransferable
        ARGS CoreTransferable --clang "${MINE_ARM64_CLANG}"
          --foundation-build "${MINE_SWIFT_ARM64_FOUNDATION_BUILD}"
        DEPENDS ${arm_foundation_inputs}
          "${CMAKE_BINARY_DIR}/swift-arm64-uniformtypeidentifiers/UniformTypeIdentifiers-record.json"
          "${MINE_SWIFT_ARM64_COMBINE_RECORD}" "${MINE_SWIFT_ARM64_CONCURRENCY}"
          src/frameworks/CoreTransferable/Swift/CoreTransferable.swift
        TARGETS mine_swift_arm64_uniformtypeidentifiers mine_swift_arm64_combine mine_swift_arm64_concurrency)
    endif()
  endif()

  mine_arm64_swift_overlay(appkit
    BUILDER tools/build_swift_sdk_overlays.py RECORD AppKit-record.json COMMANDS AppKit-commands.json
    LOCK third_party/swift-appkit.lock.json MODULES AppKit
    EXTRA_OUTPUTS "${MINE_ARM64_RUNTIME}/System/Library/Frameworks/AppKit.framework/Versions/C/AppKit"
    ARGS AppKit --clang "${MINE_ARM64_CLANG}" --foundation-build "${MINE_SWIFT_ARM64_FOUNDATION_BUILD}"
    DEPENDS ${arm_foundation_inputs} "${MINE_SWIFT_ARM64_COREGRAPHICS}" "${MINE_SWIFT_ARM64_COREGRAPHICS_MODULE}"
      "${MINE_SWIFT_ARM64_FOUNDATION_BUILD}/coregraphics-record.json"
      "${CMAKE_BINARY_DIR}/arm64-objects/guest-bootstrap/System/Library/Frameworks/AppKit.framework/Versions/C/AppKit"
      src/frameworks/AppKit/Swift/AppKit.swift src/frameworks/AppKit/Swift/ViewInvalidation.swift
      sdk/include/AppKit/NSEvent.h sdk/include/AppKit/NSImage.h
      sdk/include/AppKit/NSStackView.h sdk/include/Foundation/NSLayoutConstraint.h
    TARGETS mine_swift_arm64_foundation)

  mine_arm64_swift_overlay(accessibility FRAMEWORK
    BUILDER tools/build_swift_sdk_overlays.py RECORD Accessibility-record.json COMMANDS Accessibility-commands.json
    LOCK third_party/swift-accessibility.lock.json MODULES Accessibility
    ARGS Accessibility --foundation-build "${MINE_SWIFT_ARM64_FOUNDATION_BUILD}"
    DEPENDS ${arm_foundation_inputs}
      "${CMAKE_BINARY_DIR}/swift-arm64-appkit/AppKit-record.json"
      "${MINE_ARM64_RUNTIME}/System/Library/Frameworks/AppKit.framework/Versions/C/AppKit"
      "${MINE_SWIFT_ARM64_BUILD}/resource/macosx/AppKit.swiftmodule"
      sdk/include/AppKit/NSAccessibility.h src/frameworks/Accessibility/Swift/AccessibilityNotification.swift
    TARGETS mine_swift_arm64_appkit)

  mine_arm64_swift_overlay(os
    BUILDER tools/build_swift_sdk_overlays.py RECORD os-record.json COMMANDS os-commands.json
    LOCK third_party/swift-os.lock.json MODULES os
    ARGS os --clang "${MINE_ARM64_CLANG}" --foundation-build "${MINE_SWIFT_ARM64_FOUNDATION_BUILD}"
    DEPENDS ${arm_foundation_inputs} "${MINE_ARM64_RUNTIME}/usr/lib/system/libsystem_trace.dylib"
      "${MINE_SWIFT_ARM64_OBJC_BUILD}/ObjectiveC-record.json" "${MINE_SWIFT_ARM64_OBJC}"
      "${MINE_SWIFT_ARM64_BUILD}/resource/macosx/ObjectiveC.swiftmodule"
      src/frameworks/os/Swift/os_log.swift src/frameworks/os/Swift/os_signpost.swift
      src/frameworks/os/Swift/OSAllocatedUnfairLock.swift src/frameworks/os/Swift/OSSignposter.swift
      src/frameworks/os/OSBackend.m sdk/include/os/log.h sdk/include/os/signpost.h
      sdk/include/MineOSOverlay.h third_party/licenses/swift-LICENSE.txt
    TARGETS mine_swift_arm64_foundation)

  mine_arm64_swift_overlay(oslog
    BUILDER tools/build_swift_sdk_overlays.py RECORD OSLog-record.json COMMANDS OSLog-commands.json
    LOCK third_party/swift-oslog.lock.json MODULES OSLog
    ARGS OSLog --clang "${MINE_ARM64_CLANG}" --foundation-build "${MINE_SWIFT_ARM64_FOUNDATION_BUILD}"
    DEPENDS ${arm_foundation_inputs}
      "${MINE_ARM64_RUNTIME}/System/Library/Frameworks/OSLog.framework/Versions/A/OSLog"
      src/frameworks/OSLog/Swift/OSLogStore.swift src/frameworks/OSLog/OSLog.m sdk/include/OSLog/OSLog.h
    TARGETS mine_swift_arm64_foundation)

  if(TARGET mine_swift_arm64_darwin)
    file(GLOB_RECURSE arm_archive_sources CONFIGURE_DEPENDS
      "${CMAKE_SOURCE_DIR}/src/libraries/System/*.swift"
      "${CMAKE_SOURCE_DIR}/src/libraries/AppleArchive/*.swift")
    mine_arm64_swift_overlay(applearchive
      BUILDER tools/build_swift_applearchive.py RECORD build-record.json COMMANDS commands.json
      LOCK third_party/swift-applearchive.lock.json MODULES System AppleArchive
      ARGS --foundation-build "${MINE_SWIFT_ARM64_FOUNDATION_BUILD}"
      DEPENDS ${arm_foundation_inputs} "${MINE_SWIFT_ARM64_DARWIN_RECORD}" "${MINE_SWIFT_ARM64_DARWIN_MODULE}"
        "${MINE_SWIFT_ARM64_DARWIN_IMAGE}" "${MINE_ARM64_ZLIB}" ${arm_archive_sources}
        src/libraries/System/LICENSE.txt sdk/include/MineSystemShims.h sdk/include/MineArchiveShims.h
        sdk/include/errno.h sdk/include/fcntl.h sdk/include/unistd.h
      TARGETS mine_swift_arm64_foundation mine_swift_arm64_darwin)
  endif()

  if(TARGET mine_swift_arm64_coremedia AND TARGET mine_swift_arm64_concurrency)
    mine_arm64_swift_overlay(avfoundation
      BUILDER tools/build_swift_avfoundation.py RECORD build-record.json COMMANDS commands.json
      LOCK third_party/swift-avfoundation.lock.json MODULES AVFoundation
      ARGS --foundation-build "${MINE_SWIFT_ARM64_FOUNDATION_BUILD}"
        --coremedia-build "${CMAKE_BINARY_DIR}/swift-arm64-coremedia"
        --concurrency-build "${MINE_SWIFT_ARM64_CONCURRENCY_BUILD}"
      DEPENDS ${arm_foundation_inputs} "${CMAKE_BINARY_DIR}/swift-arm64-coremedia/CoreMedia-record.json"
        "${MINE_ARM64_RUNTIME}/usr/lib/swift/libswiftCoreMedia.dylib"
        "${MINE_SWIFT_ARM64_BUILD}/resource/macosx/CoreMedia.swiftmodule"
        "${MINE_SWIFT_ARM64_CONCURRENCY_BUILD}/build-record.json"
        "${MINE_SWIFT_ARM64_CONCURRENCY}" "${MINE_SWIFT_ARM64_BUILD}/resource/macosx/_Concurrency.swiftmodule"
        "${MINE_ARM64_RUNTIME}/System/Library/Frameworks/AVFoundation.framework/Versions/A/AVFoundation"
        src/frameworks/AVFoundation/Swift/AsyncProperty.swift sdk/include/AVFoundation/AVAsset.h
        src/frameworks/AVFoundation/AssetReader.m src/frameworks/AVFoundation/MineMovieBox.h
        sdk/include/AVFoundation/AVAssetTrack.h
      TARGETS mine_swift_arm64_foundation mine_swift_arm64_coremedia mine_swift_arm64_concurrency)
  endif()
endif()
