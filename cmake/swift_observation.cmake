# SPDX-License-Identifier: MIT
if(TARGET mine_swift_concurrency)
  set(SWIFT_OBSERVATION_BUILD "${CMAKE_BINARY_DIR}/swift-observation")
  set(SWIFT_OBSERVATION_IMAGE "${CMAKE_BINARY_DIR}/runtime/usr/lib/swift/libswiftObservation.dylib")
  set(SWIFT_OBSERVATION_MODULE "${MINE_SWIFT_BUILD}/resource/macosx/Observation.swiftmodule")
  set(SWIFT_OBSERVATION_RECORD "${SWIFT_OBSERVATION_BUILD}/build-record.json")
  add_custom_command(OUTPUT "${SWIFT_OBSERVATION_RECORD}" "${SWIFT_OBSERVATION_IMAGE}" "${SWIFT_OBSERVATION_MODULE}"
    COMMAND "${Python3_EXECUTABLE}" "${CMAKE_SOURCE_DIR}/tools/build_swift_observation.py"
      --root "${CMAKE_SOURCE_DIR}" --build "${SWIFT_OBSERVATION_BUILD}" --guest-build "${CMAKE_BINARY_DIR}"
      --swift-build "${MINE_SWIFT_BUILD}" --concurrency-build "${SWIFT_CONCURRENCY_BUILD}"
      --runtime "${CMAKE_BINARY_DIR}/runtime" --clang "${MINE_GUEST_CLANG}" --linker "${MINE_GUEST_LD}"
      --resource-dir "${MINE_GUEST_RESOURCE_DIR}" --libcxx-source "${MINE_LIBCXX_SOURCE}"
      --libcxxabi-source "${MINE_LIBCXXABI_SOURCE}"
    DEPENDS "${CMAKE_BINARY_DIR}/guest.stamp" "${MINE_SWIFT_BUILD}/build-record.json"
      "${SWIFT_CONCURRENCY_RECORD}" "${SWIFT_CONCURRENCY_IMAGE}" "${SWIFT_CONCURRENCY_MODULE}"
      tools/build_swift_observation.py tools/build_swift_runtime.py third_party/swift-observation.lock.json
      third_party/swift-observation/Observations.swift
      third_party/swift-runtime.lock.json "${MINE_GUEST_CLANG}" "${MINE_GUEST_LD}" VERBATIM)
  add_custom_target(mine_swift_observation ALL DEPENDS
    "${SWIFT_OBSERVATION_RECORD}" "${SWIFT_OBSERVATION_IMAGE}" "${SWIFT_OBSERVATION_MODULE}")
  add_dependencies(mine_swift_observation mine_swift_concurrency)
  install(FILES "${SWIFT_OBSERVATION_RECORD}" "${SWIFT_OBSERVATION_BUILD}/commands.json"
      third_party/swift-observation.lock.json DESTINATION share/mine/upstream/swift-observation COMPONENT SwiftRuntime)
endif()
