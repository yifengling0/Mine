# SPDX-License-Identifier: MIT
if(TARGET mine_swift_foundation AND TARGET mine_swift_coremedia AND TARGET mine_swift_concurrency)
  set(MINE_SWIFT_AVFOUNDATION_BUILD "${CMAKE_BINARY_DIR}/swift-avfoundation")
  set(MINE_SWIFT_AVFOUNDATION_RUNTIME "${CMAKE_BINARY_DIR}/runtime/usr/lib/swift/libswiftAVFoundation.dylib")
  set(MINE_SWIFT_AVFOUNDATION_MODULE "${MINE_SWIFT_BUILD}/resource/macosx/AVFoundation.swiftmodule")
  add_custom_command(OUTPUT "${MINE_SWIFT_AVFOUNDATION_BUILD}/build-record.json"
      "${MINE_SWIFT_AVFOUNDATION_RUNTIME}" "${MINE_SWIFT_AVFOUNDATION_MODULE}"
    COMMAND "${Python3_EXECUTABLE}" "${CMAKE_SOURCE_DIR}/tools/build_swift_avfoundation.py"
      --root "${CMAKE_SOURCE_DIR}" --build "${MINE_SWIFT_AVFOUNDATION_BUILD}"
      --guest-build "${CMAKE_BINARY_DIR}" --swift-build "${MINE_SWIFT_BUILD}"
      --foundation-build "${MINE_SWIFT_FOUNDATION_BUILD}" --coremedia-build "${MINE_SWIFT_COREMEDIA_BUILD}"
      --concurrency-build "${SWIFT_CONCURRENCY_BUILD}"
      --runtime "${CMAKE_BINARY_DIR}/runtime" --linker "${MINE_GUEST_LD}"
    DEPENDS "${CMAKE_BINARY_DIR}/guest.stamp" "${MINE_SWIFT_BUILD}/build-record.json" "${MINE_SWIFT_RUNTIME}"
      "${MINE_SWIFT_FOUNDATION_BUILD}/final-record.json" "${MINE_SWIFT_BUILD}/resource/macosx/Foundation.swiftmodule"
      "${MINE_SWIFT_COREMEDIA_BUILD}/CoreMedia-record.json" "${MINE_SWIFT_COREMEDIA_RUNTIME}" "${MINE_SWIFT_COREMEDIA_MODULE}"
      "${SWIFT_CONCURRENCY_RECORD}" "${SWIFT_CONCURRENCY_IMAGE}" "${SWIFT_CONCURRENCY_MODULE}"
      "${CMAKE_BINARY_DIR}/runtime/System/Library/Frameworks/AVFoundation.framework/Versions/A/AVFoundation"
      tools/build_swift_avfoundation.py third_party/swift-avfoundation.lock.json
      src/frameworks/AVFoundation/Swift/AsyncProperty.swift src/frameworks/AVFoundation/AVAsset.m
      src/frameworks/AVFoundation/AssetReader.m src/frameworks/AVFoundation/MineMovieBox.h
      sdk/include/AVFoundation/AVAsset.h sdk/include/AVFoundation/AVAssetTrack.h
      sdk/include/module.modulemap VERBATIM)
  add_custom_target(mine_swift_avfoundation ALL DEPENDS "${MINE_SWIFT_AVFOUNDATION_BUILD}/build-record.json"
    "${MINE_SWIFT_AVFOUNDATION_RUNTIME}" "${MINE_SWIFT_AVFOUNDATION_MODULE}")
  add_dependencies(mine_swift_avfoundation mine_swift_foundation mine_swift_coremedia mine_swift_concurrency)
  install(FILES third_party/swift-avfoundation.lock.json "${MINE_SWIFT_AVFOUNDATION_BUILD}/build-record.json"
    "${MINE_SWIFT_AVFOUNDATION_BUILD}/commands.json" DESTINATION share/mine/upstream/swift-avfoundation COMPONENT SwiftRuntime)
  install(DIRECTORY src/frameworks/AVFoundation/Swift/ DESTINATION share/mine/upstream/swift-avfoundation/source COMPONENT SwiftRuntime)
endif()
