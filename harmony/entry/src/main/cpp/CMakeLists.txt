cmake_minimum_required(VERSION 3.24)
project(MineHarmonyHost LANGUAGES C CXX ASM)
if(NOT CMAKE_SYSTEM_NAME STREQUAL "OHOS" OR NOT CMAKE_SYSTEM_PROCESSOR MATCHES "^(aarch64|arm64)$")
    message(FATAL_ERROR "Mine Harmony host requires the HarmonyOS ARM64 NDK")
endif()

get_filename_component(MINE_ROOT "${CMAKE_CURRENT_SOURCE_DIR}/../../../../.." ABSOLUTE)
set(MINE_CURL_SOURCE "${MINE_ROOT}/.cache/sources/curl-8.23.0" CACHE PATH "Locked curl source")
set(MINE_MBEDTLS_SOURCE "${MINE_ROOT}/.cache/sources/mbedtls-3.6.7" CACHE PATH "Locked Mbed TLS source")
include("${MINE_ROOT}/cmake/network.cmake")
set(CMAKE_POSITION_INDEPENDENT_CODE ON)
mine_configure_transport()
foreach(transport libcurl_static mbedtls mbedx509 mbedcrypto)
    target_compile_options(${transport} PRIVATE -ffixed-x18)
endforeach()
add_library(mine_ohos_host SHARED
    host.cpp session_bus.cpp "${MINE_ROOT}/src/loader/macho.cpp"
    "${MINE_ROOT}/src/frameworks/CoreGraphics/ImageDecode.c"
    "${MINE_ROOT}/src/loader/image.cpp" "${MINE_ROOT}/src/loader/fixups.cpp"
    "${MINE_ROOT}/src/loader/native_tls.cpp"
    "${MINE_ROOT}/src/frameworks/Security/CodeSignature.c"
    "${MINE_ROOT}/src/bridge/darwin_errno.cpp"
    "${MINE_ROOT}/src/bridge/guest_target.cpp"
    "${MINE_ROOT}/src/bridge/hardware.cpp"
    "${MINE_ROOT}/src/bridge/ifaddrs.cpp"
    "${MINE_ROOT}/src/bridge/process_snapshot.cpp"
    "${MINE_ROOT}/src/bridge/resource_limits.cpp"
    "${MINE_ROOT}/src/bridge/kernel_identity.cpp"
    "${MINE_ROOT}/src/bridge/allocation.cpp"
    "${MINE_ROOT}/src/bridge/accounts.cpp"
    "${MINE_ROOT}/src/bridge/calendar.cpp"
    "${MINE_ROOT}/src/bridge/catalog.cpp"
    "${MINE_ROOT}/src/bridge/file_abi.cpp"
    "${MINE_ROOT}/src/bridge/vm.cpp"
    "${MINE_ROOT}/src/bridge/mach_statistics.cpp"
    "${MINE_ROOT}/src/bridge/network_state.cpp"
    "${MINE_ROOT}/src/bridge/ipc.cpp"
    "${MINE_ROOT}/src/bridge/kqueue.cpp"
    "${MINE_ROOT}/src/bridge/bootstrap_channel.cpp"
    "${MINE_ROOT}/src/bridge/locale.cpp"
    "${MINE_ROOT}/src/bridge/characters.cpp"
    "${MINE_ROOT}/src/bridge/multibyte.cpp"
    "${MINE_ROOT}/src/bridge/streams.cpp"
    "${MINE_ROOT}/src/bridge/signals.cpp"
    "${MINE_ROOT}/src/bridge/sockets.cpp"
    "${MINE_ROOT}/src/bridge/dispatch_backend.cpp"
    "${MINE_ROOT}/src/bridge/dispatch_resource.cpp"
    "${MINE_ROOT}/src/system/sync.cpp"
    "${MINE_ROOT}/src/system/thread_info.cpp"
    "${MINE_ROOT}/src/platform/distributed.cpp"
    "${MINE_ROOT}/src/platform/iokit.cpp"
    "${MINE_ROOT}/src/platform/terminal.cpp"
    "${MINE_ROOT}/src/platform/http.cpp"
    "${MINE_ROOT}/src/platform/ohos/native_image.cpp"
    "${MINE_ROOT}/src/platform/ohos/native_imports.cpp"
    "${MINE_ROOT}/src/platform/ohos/native_crypto_trust.cpp"
    "${MINE_ROOT}/src/platform/ohos/native_compat.cpp"
    "${MINE_ROOT}/src/platform/ohos/native_javascript.cpp"
    "${MINE_ROOT}/src/platform/ohos/native_sound.cpp"
    "${MINE_ROOT}/src/platform/ohos/native_files.cpp"
    "${MINE_ROOT}/src/platform/ohos/native_metal.cpp"
    "${MINE_ROOT}/src/platform/ohos/native_resolver.cpp"
    "${MINE_ROOT}/src/platform/ohos/native_threads.cpp"
    "${MINE_ROOT}/src/platform/ohos/tlv_aarch64.S")
target_compile_features(mine_ohos_host PRIVATE cxx_std_20)
target_compile_options(mine_ohos_host PRIVATE -Wall -Wextra -ffixed-x18 -fvisibility=hidden)
# AppKit solves constraints synchronously on the guest UI thread. Keep the
# numerical kernel optimized in signed debug packages used on the device.
set_property(SOURCE "${MINE_ROOT}/src/platform/ohos/native_imports.cpp"
    APPEND PROPERTY COMPILE_OPTIONS "$<$<CONFIG:Debug>:-O2>")
target_include_directories(mine_ohos_host PRIVATE "${MINE_ROOT}/src" "${MINE_ROOT}/src/loader"
    "${MINE_ROOT}/experimental/metal/include" "${CMAKE_CURRENT_SOURCE_DIR}")
target_link_libraries(mine_ohos_host PRIVATE libace_napi.z.so libchild_process.so libipc_capi.so libohcrypto.so libjsvm.so libohaudio.so
    libEGL.so libGLESv3.so libnet_connection.so libhilog_ndk.z.so libqos.so libohbattery_info.so
    libcurl_static mbedtls mbedx509 mbedcrypto)

set(MINE_7ZIP_SOURCE "${MINE_ROOT}/.cache/sources/7zip-26.06" CACHE PATH "Locked 7-Zip source")
set(MINE_7ZIP_OHOS_LIBRARY "${MINE_ROOT}/.cache/7zip-ohos/lib/libmine_7zip.so" CACHE FILEPATH
    "Staged HarmonyOS ARM64 7-Zip archive reader")
if(EXISTS "${MINE_7ZIP_SOURCE}/CPP/7zip/Archive/IArchive.h" AND EXISTS "${MINE_7ZIP_OHOS_LIBRARY}")
    target_sources(mine_ohos_host PRIVATE disk_image.cpp)
    target_include_directories(mine_ohos_host SYSTEM PRIVATE "${MINE_7ZIP_SOURCE}")
    target_compile_definitions(mine_ohos_host PRIVATE MINE_OHOS_DISK_IMAGE=1)
    target_link_libraries(mine_ohos_host PRIVATE "${MINE_7ZIP_OHOS_LIBRARY}")
    if(CMAKE_LIBRARY_OUTPUT_DIRECTORY)
        set(mine_packaged_7zip "${CMAKE_LIBRARY_OUTPUT_DIRECTORY}/libmine_7zip.so")
        add_custom_command(OUTPUT "${mine_packaged_7zip}"
            COMMAND "${CMAKE_COMMAND}" -E copy "${MINE_7ZIP_OHOS_LIBRARY}" "${mine_packaged_7zip}"
            DEPENDS "${MINE_7ZIP_OHOS_LIBRARY}" VERBATIM)
        add_custom_target(mine_package_7zip DEPENDS "${mine_packaged_7zip}")
        add_dependencies(mine_ohos_host mine_package_7zip)
    endif()
elseif(CMAKE_LIBRARY_OUTPUT_DIRECTORY)
    file(REMOVE "${CMAKE_LIBRARY_OUTPUT_DIRECTORY}/libmine_7zip.so")
endif()

set(MINE_OPENSSL_OHOS_PREFIX "" CACHE PATH
    "Install prefix of OpenSSL built for HarmonyOS ARM64")
if(DEFINED ENV{MINE_OPENSSL_OHOS_PREFIX})
    set(MINE_OPENSSL_OHOS_PREFIX "$ENV{MINE_OPENSSL_OHOS_PREFIX}")
elseif(NOT MINE_OPENSSL_OHOS_PREFIX AND EXISTS "${MINE_ROOT}/.cache/openssl-ohos/lib/libcrypto.a")
    set(MINE_OPENSSL_OHOS_PREFIX "${MINE_ROOT}/.cache/openssl-ohos")
endif()
if(MINE_OPENSSL_OHOS_PREFIX)
    if(NOT EXISTS "${MINE_OPENSSL_OHOS_PREFIX}/include/openssl/evp.h" OR
       NOT EXISTS "${MINE_OPENSSL_OHOS_PREFIX}/lib/libcrypto.a")
        message(FATAL_ERROR "OpenSSL HarmonyOS ARM64 headers and static libcrypto are required at MINE_OPENSSL_OHOS_PREFIX")
    endif()
    target_sources(mine_ohos_host PRIVATE "${MINE_ROOT}/src/bridge/commoncrypto.cpp")
    target_include_directories(mine_ohos_host PRIVATE "${MINE_OPENSSL_OHOS_PREFIX}/include")
    target_link_libraries(mine_ohos_host PRIVATE "${MINE_OPENSSL_OHOS_PREFIX}/lib/libcrypto.a")
    target_link_options(mine_ohos_host PRIVATE "-Wl,--exclude-libs,libcrypto.a")
    target_compile_definitions(mine_ohos_host PRIVATE MINE_OHOS_COMMONCRYPTO=1)
endif()

set(MINE_XAR_OHOS_PREFIX "${MINE_ROOT}/.cache/xar-ohos" CACHE PATH
    "Staged ARM64 XAR engine built with tools/build_ohos_xar.py")
if(MINE_OPENSSL_OHOS_PREFIX AND EXISTS "${MINE_XAR_OHOS_PREFIX}/include/xar.h"
   AND EXISTS "${MINE_XAR_OHOS_PREFIX}/lib/libxar.a"
   AND EXISTS "${MINE_XAR_OHOS_PREFIX}/lib/libxml2.a"
   AND EXISTS "${MINE_XAR_OHOS_PREFIX}/lib/libbz2.a"
   AND EXISTS "${MINE_XAR_OHOS_PREFIX}/lib/liblzma.a")
    target_sources(mine_ohos_host PRIVATE "${MINE_ROOT}/src/platform/xar.cpp")
    target_include_directories(mine_ohos_host PRIVATE "${MINE_XAR_OHOS_PREFIX}/include")
    target_link_libraries(mine_ohos_host PRIVATE "${MINE_XAR_OHOS_PREFIX}/lib/libxar.a"
        "${MINE_XAR_OHOS_PREFIX}/lib/libxml2.a" "${MINE_XAR_OHOS_PREFIX}/lib/libbz2.a"
        "${MINE_XAR_OHOS_PREFIX}/lib/liblzma.a" libz.so)
    target_link_options(mine_ohos_host PRIVATE "-Wl,--exclude-libs,libxar.a:libxml2.a:libbz2.a:liblzma.a")
    target_compile_definitions(mine_ohos_host PRIVATE MINE_OHOS_XAR=1)
endif()

set(MINE_METAL_OHOS_PREFIX "${MINE_ROOT}/.cache/metal-ohos" CACHE PATH
    "Install prefix of the HarmonyOS build of experimental/metal")
if(CMAKE_LIBRARY_OUTPUT_DIRECTORY)
    file(GLOB mine_metal_backend CONFIGURE_DEPENDS "${MINE_METAL_OHOS_PREFIX}/lib/libmine_metal_ohos.so")
    set(mine_packaged_metal "${CMAKE_LIBRARY_OUTPUT_DIRECTORY}/libmine_metal_ohos.so")
    if(mine_metal_backend)
        # Hvigor packages the native build output for arm64-v8a.
        add_custom_command(OUTPUT "${mine_packaged_metal}"
            COMMAND "${CMAKE_COMMAND}" -E make_directory "${CMAKE_LIBRARY_OUTPUT_DIRECTORY}"
            COMMAND "${CMAKE_COMMAND}" -E copy "${mine_metal_backend}" "${mine_packaged_metal}"
            DEPENDS "${mine_metal_backend}"
            VERBATIM)
        add_custom_target(mine_package_metal DEPENDS "${mine_packaged_metal}")
        add_dependencies(mine_ohos_host mine_package_metal)
    else()
        file(REMOVE "${mine_packaged_metal}")
    endif()
endif()

set(MINE_WAYLAND_PREFIX "${MINE_ROOT}/.cache/wayland-ohos" CACHE PATH
    "Staged OpenHarmony Wayland libraries and protocol sources")
if(EXISTS "${MINE_WAYLAND_PREFIX}/lib/libwayland-server.a"
   AND EXISTS "${MINE_WAYLAND_PREFIX}/lib/libwayland-client.a"
   AND EXISTS "${MINE_WAYLAND_PREFIX}/lib/libxkbcommon.a")
    target_sources(mine_ohos_host PRIVATE wayland_probe.cpp wayland_gles.cpp native_drawable.cpp
        "${MINE_ROOT}/src/platform/opengl.cpp"
        "${MINE_ROOT}/src/platform/wayland.cpp"
        "${MINE_ROOT}/src/platform/ui_gpu.cpp"
        "${MINE_ROOT}/src/platform/ui_gpu_bridge.cpp"
        "${MINE_WAYLAND_PREFIX}/include/xdg-shell-protocol.c")
    set_property(SOURCE "${MINE_ROOT}/src/platform/ui_gpu.cpp"
        APPEND PROPERTY COMPILE_DEFINITIONS MINE_UI_GLES=1)
    target_compile_definitions(mine_ohos_host PRIVATE HSM_WAYLAND_PROBE=1 MINE_OHOS_WINDOW_CLIENT=1)
    target_include_directories(mine_ohos_host PRIVATE "${MINE_WAYLAND_PREFIX}/include" "${CMAKE_CURRENT_SOURCE_DIR}")
    target_link_libraries(mine_ohos_host PRIVATE "${MINE_WAYLAND_PREFIX}/lib/libwayland-server.a"
        "${MINE_WAYLAND_PREFIX}/lib/libwayland-cursor.a"
        "${MINE_WAYLAND_PREFIX}/lib/libwayland-egl.a"
        "${MINE_WAYLAND_PREFIX}/lib/libwayland-client.a"
        "${MINE_WAYLAND_PREFIX}/lib/libxkbcommon.a"
        "${MINE_WAYLAND_PREFIX}/lib/libffi.a" libnative_window.so libnative_buffer.so libnative_image.so
        libnative_display_manager.so)
    set_property(SOURCE wayland_probe.cpp APPEND PROPERTY COMPILE_OPTIONS "$<$<CONFIG:Debug>:-O2>")
    if(EXISTS "${MINE_WAYLAND_PREFIX}/include/mine-data-control-server.h" AND
       EXISTS "${MINE_WAYLAND_PREFIX}/include/mine-data-control.h" AND
       EXISTS "${MINE_WAYLAND_PREFIX}/include/mine-data-control.c")
        target_sources(mine_ohos_host PRIVATE wayland_clipboard.cpp
            "${MINE_ROOT}/src/platform/pasteboard.cpp" "${MINE_WAYLAND_PREFIX}/include/mine-data-control.c")
        target_compile_definitions(mine_ohos_host PRIVATE MINE_HAVE_OHOS_CLIPBOARD=1)
    endif()
endif()

set(MINE_FONT_PREFIX "${MINE_ROOT}/.cache/fonts-ohos" CACHE PATH "Staged HarmonyOS font libraries")
set(MINE_HARFBUZZ_SOURCE "${MINE_ROOT}/.cache/sources/harfbuzz-3ef8709829a5884517ad91a97b32b9435b2f20d1"
    CACHE PATH "Locked upstream HarfBuzz sources")
if(EXISTS "${MINE_FONT_PREFIX}/lib/libfontconfig.a" AND EXISTS "${MINE_HARFBUZZ_SOURCE}/src/harfbuzz.cc")
    add_library(mine_harfbuzz_ohos STATIC "${MINE_HARFBUZZ_SOURCE}/src/harfbuzz.cc")
    target_include_directories(mine_harfbuzz_ohos SYSTEM PUBLIC "${MINE_HARFBUZZ_SOURCE}/src")
    set_target_properties(mine_harfbuzz_ohos PROPERTIES CXX_STANDARD 17)
    target_compile_definitions(mine_harfbuzz_ohos PRIVATE HAVE_PTHREAD=1 HAVE_MMAP=1
        HAVE_SYS_MMAN_H=1 HAVE_UNISTD_H=1)
    target_compile_options(mine_harfbuzz_ohos PRIVATE -O1 -g0 -w -ffixed-x18)
    target_sources(mine_ohos_host PRIVATE "${MINE_ROOT}/src/platform/fonts.cpp")
    target_compile_definitions(mine_ohos_host PRIVATE MINE_OHOS_FONTS=1)
    if(EXISTS "${MINE_WAYLAND_PREFIX}/lib/libwayland-server.a"
       AND EXISTS "${MINE_WAYLAND_PREFIX}/lib/libwayland-client.a"
       AND EXISTS "${MINE_WAYLAND_PREFIX}/lib/libxkbcommon.a")
        target_compile_definitions(mine_ohos_host PRIVATE MINE_OHOS_GPU_FONTS=1)
    endif()
    target_include_directories(mine_ohos_host SYSTEM PRIVATE "${MINE_FONT_PREFIX}/include"
        "${MINE_FONT_PREFIX}/include/freetype2")
    target_include_directories(mine_ohos_host PRIVATE "${MINE_ROOT}/.cache/framework-tables")
    target_link_libraries(mine_ohos_host PRIVATE mine_harfbuzz_ohos
        "${MINE_FONT_PREFIX}/lib/libfontconfig.a" "${MINE_FONT_PREFIX}/lib/libfreetype.a"
        "${MINE_FONT_PREFIX}/lib/libexpat.a")
endif()
