# SPDX-License-Identifier: MIT
if(MINE_BUILD_SWIFT_DISPATCH)
  set(MINE_SWIFT_NETWORK_BUILD "${CMAKE_BINARY_DIR}/swift-network")
  set(MINE_SWIFT_NETWORK_RUNTIME "${CMAKE_BINARY_DIR}/runtime/System/Library/Frameworks/Network.framework/Versions/A/Network")
  set(MINE_SWIFT_NETWORK_MODULE "${MINE_SWIFT_BUILD}/resource/macosx/Network.swiftmodule")
  set(MINE_SWIFT_NETWORK_C_LIBRARY "${CMAKE_BINARY_DIR}/runtime/usr/lib/libnetwork.dylib")
  add_custom_command(OUTPUT "${MINE_SWIFT_NETWORK_BUILD}/build-record.json"
      "${MINE_SWIFT_NETWORK_RUNTIME}" "${MINE_SWIFT_NETWORK_MODULE}" "${MINE_SWIFT_NETWORK_C_LIBRARY}"
    COMMAND "${Python3_EXECUTABLE}" "${CMAKE_SOURCE_DIR}/tools/build_swift_network.py"
      --root "${CMAKE_SOURCE_DIR}" --build "${MINE_SWIFT_NETWORK_BUILD}"
      --guest-build "${CMAKE_BINARY_DIR}" --swift-build "${MINE_SWIFT_BUILD}"
      --foundation-build "${MINE_SWIFT_FOUNDATION_BUILD}" --dispatch-build "${MINE_SWIFT_DISPATCH_BUILD}"
      --runtime "${CMAKE_BINARY_DIR}/runtime" --linker "${MINE_GUEST_LD}" --clang "${MINE_GUEST_CLANG}"
    DEPENDS "${CMAKE_BINARY_DIR}/guest.stamp" "${MINE_SWIFT_BUILD}/build-record.json" "${MINE_SWIFT_RUNTIME}"
      "${MINE_SWIFT_FOUNDATION_BUILD}/final-record.json" "${MINE_SWIFT_BUILD}/resource/macosx/Foundation.swiftmodule"
      "${MINE_SWIFT_DISPATCH_RECORD}" "${MINE_SWIFT_DISPATCH_RUNTIME}" "${MINE_SWIFT_DISPATCH_MODULE}"
      "${CMAKE_BINARY_DIR}/runtime/usr/lib/system/libdispatch.dylib"
      "${CMAKE_BINARY_DIR}/runtime/usr/lib/libSystem.B.dylib"
      tools/build_swift_network.py third_party/swift-network.lock.json third_party/licenses/swift-LICENSE.txt
      src/frameworks/Network/Swift/NWPath.swift src/frameworks/Network/PathMonitor.m
      src/frameworks/Network/NWPath.m src/bridge/network_state.cpp src/bridge/network_events.hpp
      src/system/network_state.c sdk/include/mine/network_state_abi.h sdk/include/Network/MineNetworkShims.h
      sdk/include/module.modulemap VERBATIM)
  add_custom_target(mine_swift_network ALL DEPENDS "${MINE_SWIFT_NETWORK_BUILD}/build-record.json"
    "${MINE_SWIFT_NETWORK_RUNTIME}" "${MINE_SWIFT_NETWORK_MODULE}" "${MINE_SWIFT_NETWORK_C_LIBRARY}")
  add_dependencies(mine_swift_network mine_swift_foundation mine_swift_dispatch)
  install(FILES third_party/swift-network.lock.json "${MINE_SWIFT_NETWORK_BUILD}/build-record.json"
    "${MINE_SWIFT_NETWORK_BUILD}/commands.json" DESTINATION share/mine/upstream/swift-network COMPONENT SwiftRuntime)
  install(DIRECTORY src/frameworks/Network/ DESTINATION share/mine/upstream/swift-network/source COMPONENT SwiftRuntime)
endif()
