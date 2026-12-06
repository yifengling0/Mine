# SPDX-License-Identifier: MIT
if(TARGET mine_swift_foundation)
  set(SWIFT_APPKIT_BUILD "${CMAKE_BINARY_DIR}/swift-appkit")
  set(SWIFT_APPKIT_RECORD "${SWIFT_APPKIT_BUILD}/AppKit-record.json")
  set(SWIFT_APPKIT_IMAGE "${CMAKE_BINARY_DIR}/runtime/System/Library/Frameworks/AppKit.framework/Versions/C/AppKit")
  set(SWIFT_APPKIT_LEGACY "${CMAKE_BINARY_DIR}/runtime/usr/lib/swift/libswiftAppKit.dylib")
  set(SWIFT_APPKIT_MODULE "${MINE_SWIFT_BUILD}/resource/macosx/AppKit.swiftmodule")
  set(SWIFT_APPKIT_LOCK "${CMAKE_SOURCE_DIR}/third_party/swift-appkit.lock.json")
  add_custom_command(OUTPUT "${SWIFT_APPKIT_RECORD}" "${SWIFT_APPKIT_IMAGE}"
      "${SWIFT_APPKIT_LEGACY}" "${SWIFT_APPKIT_MODULE}"
    COMMAND "${Python3_EXECUTABLE}" "${CMAKE_SOURCE_DIR}/tools/build_swift_sdk_overlays.py" AppKit
      --root "${CMAKE_SOURCE_DIR}" --build "${SWIFT_APPKIT_BUILD}" --guest-build "${CMAKE_BINARY_DIR}"
      --swift-build "${MINE_SWIFT_BUILD}" --foundation-build "${MINE_SWIFT_FOUNDATION_BUILD}"
      --runtime "${CMAKE_BINARY_DIR}/runtime" --linker "${MINE_GUEST_LD}" --clang "${MINE_GUEST_CLANG}"
    DEPENDS "${CMAKE_BINARY_DIR}/guest.stamp" "${MINE_SWIFT_FOUNDATION_BUILD}/final-record.json"
      "${MINE_SWIFT_FOUNDATION_BUILD}/coregraphics-record.json" "${SWIFT_APPKIT_LOCK}"
      "${CMAKE_BINARY_DIR}/guest-bootstrap/System/Library/Frameworks/AppKit.framework/Versions/C/AppKit"
      tools/build_swift_sdk_overlays.py tools/build_swift_runtime.py tools/guest_versions.py
      sdk/include/module.modulemap sdk/include/AppKit/NSEvent.h sdk/include/AppKit/NSImage.h
      sdk/include/AppKit/NSStackView.h sdk/include/Foundation/NSLayoutConstraint.h
      src/frameworks/AppKit/Swift/AppKit.swift src/frameworks/AppKit/Swift/ViewInvalidation.swift
    VERBATIM)
  add_custom_target(mine_swift_appkit ALL DEPENDS "${SWIFT_APPKIT_RECORD}"
    "${SWIFT_APPKIT_IMAGE}" "${SWIFT_APPKIT_LEGACY}" "${SWIFT_APPKIT_MODULE}")
  add_dependencies(mine_swift_appkit mine_swift_foundation)
  install(FILES "${SWIFT_APPKIT_LOCK}" "${SWIFT_APPKIT_RECORD}" "${SWIFT_APPKIT_BUILD}/AppKit-commands.json"
    DESTINATION share/mine/upstream/swift-appkit COMPONENT SwiftRuntime)

  set(accessibility_build "${CMAKE_BINARY_DIR}/swift-accessibility")
  set(accessibility_image "${CMAKE_BINARY_DIR}/runtime/System/Library/Frameworks/Accessibility.framework/Versions/A/Accessibility")
  set(accessibility_module "${MINE_SWIFT_BUILD}/resource/macosx/Accessibility.swiftmodule")
  set(accessibility_record "${accessibility_build}/Accessibility-record.json")
  add_custom_command(OUTPUT "${accessibility_record}" "${accessibility_image}" "${accessibility_module}"
    COMMAND "${Python3_EXECUTABLE}" "${CMAKE_SOURCE_DIR}/tools/build_swift_sdk_overlays.py" Accessibility
      --root "${CMAKE_SOURCE_DIR}" --build "${accessibility_build}" --guest-build "${CMAKE_BINARY_DIR}"
      --swift-build "${MINE_SWIFT_BUILD}" --foundation-build "${MINE_SWIFT_FOUNDATION_BUILD}"
      --runtime "${CMAKE_BINARY_DIR}/runtime" --linker "${MINE_GUEST_LD}"
    DEPENDS "${SWIFT_APPKIT_RECORD}" "${SWIFT_APPKIT_IMAGE}" "${SWIFT_APPKIT_MODULE}"
      "${MINE_SWIFT_FOUNDATION_BUILD}/final-record.json" tools/build_swift_sdk_overlays.py
      third_party/swift-accessibility.lock.json sdk/include/AppKit/NSAccessibility.h
      src/frameworks/Accessibility/Swift/AccessibilityNotification.swift VERBATIM)
  add_custom_target(mine_swift_accessibility ALL
    DEPENDS "${accessibility_record}" "${accessibility_image}" "${accessibility_module}")
  add_dependencies(mine_swift_accessibility mine_swift_appkit)
  install(FILES third_party/swift-accessibility.lock.json "${accessibility_record}"
    "${accessibility_build}/Accessibility-commands.json"
    DESTINATION share/mine/upstream/swift-accessibility COMPONENT SwiftRuntime)
endif()
