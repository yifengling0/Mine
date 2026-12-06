cmake_minimum_required(VERSION 3.24)
project(MineMacOS VERSION 0.1.0 LANGUAGES C CXX ASM)
if(NOT CMAKE_SYSTEM_NAME STREQUAL "Linux" OR NOT CMAKE_SYSTEM_PROCESSOR MATCHES "^(x86_64|amd64|AMD64)$")
  message(FATAL_ERROR "Mine currently executes on x86_64 Linux only")
endif()
set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(MINE_SYSVIPC_INPUTS tools/build_sysvipc.py src/runtime/sysvipc/darwin.c
  sdk/include/sys/ipc.h sdk/include/sys/sem.h sdk/include/sys/shm.h
  third_party/hsl-sysvipc/sysvipc.c third_party/recipes/hsl-sysvipc.json
  third_party/patches/hsl-sysvipc-darwin.patch third_party/licenses/HSL-SysV-LGPL-2.1.txt)
set(MINE_CURL_SOURCE "${CMAKE_SOURCE_DIR}/.cache/sources/curl-8.23.0" CACHE PATH "Locked curl source")
set(MINE_MBEDTLS_SOURCE "${CMAKE_SOURCE_DIR}/.cache/sources/mbedtls-3.6.7" CACHE PATH "Locked Mbed TLS source")
set(MINE_LCMS_SOURCE "${CMAKE_SOURCE_DIR}/.cache/sources/Little-CMS-7717fce0d85447ef3b2df0cca2e99207c15eeecd" CACHE PATH "Locked Little CMS core source")
if(NOT EXISTS "${MINE_CURL_SOURCE}/lib/easy.c" OR NOT EXISTS "${MINE_MBEDTLS_SOURCE}/library/ssl_tls.c")
  message(FATAL_ERROR "Prepare the locked HTTP transport with python3 tools/fetch_sources.py network")
endif()
if(NOT EXISTS "${MINE_LCMS_SOURCE}/include/lcms2.h")
  message(FATAL_ERROR "Prepare the locked ColorSync engine with python3 tools/fetch_sources.py lcms2")
endif()
file(GLOB_RECURSE SECURITY_MBEDTLS_INPUTS CONFIGURE_DEPENDS
  "${MINE_MBEDTLS_SOURCE}/include/*.h" "${MINE_MBEDTLS_SOURCE}/library/*.c" "${MINE_MBEDTLS_SOURCE}/library/*.h")
file(GLOB_RECURSE CURL_GUEST_INPUTS CONFIGURE_DEPENDS
  "${MINE_CURL_SOURCE}/lib/*" "${MINE_CURL_SOURCE}/include/*"
  "${CMAKE_SOURCE_DIR}/src/runtime/curl/*")
include(cmake/network.cmake)
file(GLOB MINE_NATPMP_INPUTS CONFIGURE_DEPENDS "${CMAKE_SOURCE_DIR}/third_party/libnatpmp/*")
file(GLOB MINE_GLOB_INPUTS CONFIGURE_DEPENDS "${CMAKE_SOURCE_DIR}/third_party/apple-glob/*")
include(cmake/pdf.cmake)
mine_configure_transport()
find_package(Threads REQUIRED)
find_package(PkgConfig REQUIRED)
pkg_check_modules(MINE_SOUND REQUIRED IMPORTED_TARGET libpulse)
pkg_check_modules(MINE_DNSSD REQUIRED IMPORTED_TARGET avahi-client)
pkg_check_modules(MINE_GSS REQUIRED IMPORTED_TARGET krb5-gssapi)
pkg_check_modules(MINE_SECRET REQUIRED IMPORTED_TARGET libsecret-unstable glib-2.0>=2.66)
pkg_check_modules(MINE_EGL REQUIRED IMPORTED_TARGET egl>=1.5 wayland-egl)
pkg_check_modules(MINE_SCREEN REQUIRED IMPORTED_TARGET libpipewire-0.3>=0.3.34 gio-unix-2.0)
pkg_check_modules(MINE_DESKTOP REQUIRED IMPORTED_TARGET wayland-client wayland-cursor xkbcommon)
pkg_check_modules(MINE_XKB_COMPOSE QUIET xkbcommon>=1.6)
pkg_check_modules(MINE_DRM_DISPLAY QUIET IMPORTED_TARGET libdrm)
pkg_check_modules(MINE_UDEV QUIET IMPORTED_TARGET libudev)
pkg_check_modules(MINE_FONT_DISCOVERY REQUIRED IMPORTED_TARGET fontconfig)
pkg_check_modules(MINE_ARCHIVE REQUIRED IMPORTED_TARGET libarchive)
set(MINE_FREETYPE_SOURCE "${CMAKE_SOURCE_DIR}/.cache/sources/freetype-42608f77f20749dd6ddc9e0536788eaad70ea4b5" CACHE PATH "Locked upstream FreeType sources")
set(MINE_HARFBUZZ_SOURCE "${CMAKE_SOURCE_DIR}/.cache/sources/harfbuzz-3ef8709829a5884517ad91a97b32b9435b2f20d1" CACHE PATH "Locked upstream HarfBuzz sources")
if(NOT EXISTS "${MINE_FREETYPE_SOURCE}/src/base/ftbase.c" OR NOT EXISTS "${MINE_HARFBUZZ_SOURCE}/src/harfbuzz.cc")
  message(FATAL_ERROR "Prepare the locked text libraries with python3 tools/fetch_sources.py text")
endif()
foreach(feature ZLIB BZIP2 PNG HARFBUZZ BROTLI)
  set(FT_DISABLE_${feature} ON CACHE BOOL "Self-contained renderer" FORCE)
endforeach()
add_subdirectory("${MINE_FREETYPE_SOURCE}" "${CMAKE_BINARY_DIR}/host-freetype" EXCLUDE_FROM_ALL)
add_library(mine_harfbuzz STATIC "${MINE_HARFBUZZ_SOURCE}/src/harfbuzz.cc")
target_include_directories(mine_harfbuzz SYSTEM PUBLIC "${MINE_HARFBUZZ_SOURCE}/src")
set_target_properties(mine_harfbuzz PROPERTIES CXX_STANDARD 17)
# HarfBuzz's normal Linux file loader maps font data instead of copying every
# fallback candidate in full. Its upstream fread fallback remains available.
target_compile_definitions(mine_harfbuzz PRIVATE HAVE_PTHREAD=1
  HAVE_MMAP=1 HAVE_SYS_MMAN_H=1 HAVE_UNISTD_H=1)
target_compile_options(mine_harfbuzz PRIVATE -O1 -g0 -w)
pkg_get_variable(MINE_PROTOCOLS wayland-protocols pkgdatadir)
find_program(MINE_WAYLAND_SCANNER wayland-scanner REQUIRED)
set(MINE_XDG_XML "${MINE_PROTOCOLS}/stable/xdg-shell/xdg-shell.xml")
set(MINE_XDG_HEADER "${CMAKE_CURRENT_BINARY_DIR}/mine-xdg-shell-client.h")
set(MINE_XDG_CODE "${CMAKE_CURRENT_BINARY_DIR}/mine-xdg-shell.c")
add_custom_command(OUTPUT "${MINE_XDG_HEADER}" "${MINE_XDG_CODE}"
    COMMAND "${MINE_WAYLAND_SCANNER}" client-header "${MINE_XDG_XML}" "${MINE_XDG_HEADER}"
    COMMAND "${MINE_WAYLAND_SCANNER}" private-code "${MINE_XDG_XML}" "${MINE_XDG_CODE}"
    DEPENDS "${MINE_XDG_XML}" VERBATIM)
set(MINE_CLIP_XML "${MINE_PROTOCOLS}/staging/ext-data-control/ext-data-control-v1.xml")
set(MINE_CLIP_HEADER "${CMAKE_CURRENT_BINARY_DIR}/mine-data-control.h")
set(MINE_CLIP_CODE "${CMAKE_CURRENT_BINARY_DIR}/mine-data-control.c")
add_custom_command(OUTPUT "${MINE_CLIP_HEADER}" "${MINE_CLIP_CODE}"
  COMMAND "${MINE_WAYLAND_SCANNER}" client-header "${MINE_CLIP_XML}" "${MINE_CLIP_HEADER}"
  COMMAND "${MINE_WAYLAND_SCANNER}" private-code "${MINE_CLIP_XML}" "${MINE_CLIP_CODE}"
  DEPENDS "${MINE_CLIP_XML}" VERBATIM)
set(MINE_OUTPUT_XML "${MINE_PROTOCOLS}/unstable/xdg-output/xdg-output-unstable-v1.xml")
set(MINE_OUTPUT_HEADER "${CMAKE_CURRENT_BINARY_DIR}/mine-xdg-output-client.h")
set(MINE_OUTPUT_CODE "${CMAKE_CURRENT_BINARY_DIR}/mine-xdg-output.c")
add_custom_command(OUTPUT "${MINE_OUTPUT_HEADER}" "${MINE_OUTPUT_CODE}"
  COMMAND "${MINE_WAYLAND_SCANNER}" client-header "${MINE_OUTPUT_XML}" "${MINE_OUTPUT_HEADER}"
  COMMAND "${MINE_WAYLAND_SCANNER}" private-code "${MINE_OUTPUT_XML}" "${MINE_OUTPUT_CODE}"
  DEPENDS "${MINE_OUTPUT_XML}" VERBATIM)
set(MINE_ACTIVATION_XML "${MINE_PROTOCOLS}/staging/xdg-activation/xdg-activation-v1.xml")
if(EXISTS "${MINE_ACTIVATION_XML}")
  set(MINE_ACTIVATION_HEADER "${CMAKE_CURRENT_BINARY_DIR}/mine-xdg-activation-client.h")
  set(MINE_ACTIVATION_CODE "${CMAKE_CURRENT_BINARY_DIR}/mine-xdg-activation.c")
  add_custom_command(OUTPUT "${MINE_ACTIVATION_HEADER}" "${MINE_ACTIVATION_CODE}"
    COMMAND "${MINE_WAYLAND_SCANNER}" client-header "${MINE_ACTIVATION_XML}" "${MINE_ACTIVATION_HEADER}"
    COMMAND "${MINE_WAYLAND_SCANNER}" private-code "${MINE_ACTIVATION_XML}" "${MINE_ACTIVATION_CODE}"
    DEPENDS "${MINE_ACTIVATION_XML}" VERBATIM)
endif()
find_package(Python3 3.12 REQUIRED COMPONENTS Interpreter)
add_library(mine_core STATIC src/loader/macho.cpp src/loader/image.cpp src/loader/loader.cpp src/loader/commpage.cpp src/loader/fixups.cpp src/loader/native_tls.cpp
  src/loader/code_signing.cpp src/frameworks/Security/CodeSignature.c
  src/arm64/cpu.cpp src/arm64/jit.cpp src/arm64/runtime.cpp src/arm64/opengl.cpp
  src/bridge/capture.cpp src/bridge/ipc.cpp src/bridge/host.cpp src/bridge/darwin_errno.cpp src/bridge/login_items.cpp src/bridge/tlv.S src/bridge/lazy_bind.S src/bridge/unixthread_start.S src/bridge/thread_entry.c src/bridge/format.cpp
  src/bridge/locale.cpp src/bridge/characters.cpp src/bridge/multibyte.cpp src/bridge/filesystem.cpp src/bridge/file_abi.cpp src/bridge/sockets.cpp src/bridge/network_interfaces.cpp src/bridge/network_state.cpp src/bridge/wifi.cpp src/bridge/ifaddrs.cpp src/bridge/kernel_identity.cpp src/bridge/glob.cpp
  src/bridge/streams.cpp src/bridge/calendar.cpp src/bridge/catalog.cpp src/bridge/catalog_search.cpp src/bridge/allocation.cpp src/bridge/vm.cpp
  src/bridge/process.cpp src/bridge/process_snapshot.cpp src/bridge/resource_limits.cpp src/bridge/hardware.cpp src/bridge/spawn.cpp src/bridge/task.cpp src/bridge/mach_statistics.cpp src/bridge/guest_target.cpp src/bridge/accounts.cpp src/bridge/diagnostics.cpp src/bridge/signals.cpp src/bridge/dispatch_backend.cpp src/bridge/dispatch_proc.cpp src/bridge/dispatch_resource.cpp
  src/bridge/kqueue.cpp
  src/system/sync.cpp src/system/threads.cpp src/system/thread_info.cpp src/platform/wayland.cpp src/platform/fonts.cpp src/platform/http.cpp src/platform/pdf_bridge.cpp src/platform/web_frame.cpp src/platform/sound.cpp src/platform/app_discovery.cpp src/platform/xar.cpp
  src/platform/distributed.cpp src/platform/netservice.cpp src/platform/displays.cpp src/platform/status_bridge.cpp src/platform/pasteboard.cpp src/platform/workspace.cpp src/platform/xml.cpp src/platform/iokit.cpp src/platform/power.cpp src/platform/opengl.cpp src/platform/hypervisor_kvm.cpp "${MINE_CLIP_HEADER}" "${MINE_CLIP_CODE}" "${MINE_OUTPUT_HEADER}" "${MINE_OUTPUT_CODE}" "${MINE_XDG_HEADER}" "${MINE_XDG_CODE}")
target_include_directories(mine_core PUBLIC src/loader)
target_include_directories(mine_core PRIVATE "${CMAKE_CURRENT_BINARY_DIR}")
if(MINE_XKB_COMPOSE_FOUND)
  target_compile_definitions(mine_core PRIVATE MINE_HAVE_XKB_COMPOSE_ITERATOR=1)
endif()
if(EXISTS "${MINE_ACTIVATION_XML}")
  target_sources(mine_core PRIVATE "${MINE_ACTIVATION_HEADER}" "${MINE_ACTIVATION_CODE}")
  target_compile_definitions(mine_core PRIVATE MINE_HAVE_XDG_ACTIVATION=1)
endif()
set(MINE_OPTIONAL_WAYLAND_PROTOCOLS
  unstable/pointer-constraints/pointer-constraints-unstable-v1
  unstable/relative-pointer/relative-pointer-unstable-v1
  staging/pointer-warp/pointer-warp-v1
  stable/presentation-time/presentation-time)
foreach(PROTOCOL IN LISTS MINE_OPTIONAL_WAYLAND_PROTOCOLS)
  set(PROTOCOL_XML "${MINE_PROTOCOLS}/${PROTOCOL}.xml")
  if(EXISTS "${PROTOCOL_XML}")
    get_filename_component(PROTOCOL_NAME "${PROTOCOL}" NAME)
    set(PROTOCOL_HEADER "${CMAKE_CURRENT_BINARY_DIR}/mine-${PROTOCOL_NAME}-client.h")
    set(PROTOCOL_CODE "${CMAKE_CURRENT_BINARY_DIR}/mine-${PROTOCOL_NAME}.c")
    add_custom_command(OUTPUT "${PROTOCOL_HEADER}" "${PROTOCOL_CODE}"
      COMMAND "${MINE_WAYLAND_SCANNER}" client-header "${PROTOCOL_XML}" "${PROTOCOL_HEADER}"
      COMMAND "${MINE_WAYLAND_SCANNER}" private-code "${PROTOCOL_XML}" "${PROTOCOL_CODE}"
      DEPENDS "${PROTOCOL_XML}" VERBATIM)
    target_sources(mine_core PRIVATE "${PROTOCOL_HEADER}" "${PROTOCOL_CODE}")
    string(REPLACE "-" "_" PROTOCOL_DEFINE "${PROTOCOL_NAME}")
    string(TOUPPER "${PROTOCOL_DEFINE}" PROTOCOL_DEFINE)
    if(PROTOCOL_NAME STREQUAL "presentation-time")
      set_property(SOURCE src/platform/wayland.cpp APPEND PROPERTY
        COMPILE_DEFINITIONS "MINE_HAVE_${PROTOCOL_DEFINE}=1")
    else()
      target_compile_definitions(mine_core PRIVATE "MINE_HAVE_${PROTOCOL_DEFINE}=1")
    endif()
    install(FILES "${PROTOCOL_XML}" DESTINATION share/mine/upstream/wayland-protocols)
  endif()
endforeach()
target_link_libraries(mine_core PUBLIC Threads::Threads PkgConfig::MINE_DESKTOP freetype mine_harfbuzz PkgConfig::MINE_FONT_DISCOVERY)
target_link_libraries(mine_core PRIVATE PkgConfig::MINE_SOUND PkgConfig::MINE_DNSSD libcurl_static mbedtls mbedx509 mbedcrypto resolv)
target_link_libraries(mine_core PRIVATE PkgConfig::MINE_EGL PkgConfig::MINE_ARCHIVE)
if(MINE_UDEV_FOUND)
  set_property(SOURCE src/platform/iokit.cpp APPEND PROPERTY COMPILE_DEFINITIONS MINE_HAVE_UDEV)
  target_link_libraries(mine_core PRIVATE PkgConfig::MINE_UDEV)
endif()
if(MINE_DRM_DISPLAY_FOUND)
  set_property(SOURCE src/platform/displays.cpp APPEND PROPERTY COMPILE_DEFINITIONS MINE_DRM_DISPLAY)
  target_link_libraries(mine_core PRIVATE PkgConfig::MINE_DRM_DISPLAY)
endif()
target_sources(mine_core PRIVATE src/platform/screen_capture.cpp src/platform/ycbcr.cpp)
set_property(SOURCE src/platform/ycbcr.cpp APPEND PROPERTY COMPILE_OPTIONS -ffp-contract=off -fno-math-errno)
target_link_libraries(mine_core PRIVATE PkgConfig::MINE_SCREEN)
pkg_check_modules(MINE_CGL_SHADERC QUIET IMPORTED_TARGET shaderc)
set(MINE_CGL_DMABUF_XML "${MINE_PROTOCOLS}/stable/linux-dmabuf/linux-dmabuf-v1.xml")
if(MINE_CGL_SHADERC_FOUND AND EXISTS "${MINE_CGL_DMABUF_XML}")
  set(MINE_CGL_DMABUF_HEADER "${CMAKE_CURRENT_BINARY_DIR}/mine-cgl-dmabuf.h")
  set(MINE_CGL_DMABUF_CODE "${CMAKE_CURRENT_BINARY_DIR}/mine-cgl-dmabuf.c")
  add_custom_command(OUTPUT "${MINE_CGL_DMABUF_HEADER}" "${MINE_CGL_DMABUF_CODE}"
    COMMAND "${MINE_WAYLAND_SCANNER}" client-header "${MINE_CGL_DMABUF_XML}" "${MINE_CGL_DMABUF_HEADER}"
    COMMAND "${MINE_WAYLAND_SCANNER}" private-code "${MINE_CGL_DMABUF_XML}" "${MINE_CGL_DMABUF_CODE}"
    DEPENDS "${MINE_CGL_DMABUF_XML}" VERBATIM)
  target_sources(mine_core PRIVATE src/platform/glsl_video.cpp src/platform/cgl_video.cpp
    src/platform/video_present.cpp "${MINE_CGL_DMABUF_HEADER}" "${MINE_CGL_DMABUF_CODE}")
  target_compile_definitions(mine_core PRIVATE MINE_HAVE_CGL_VIDEO=1)
  target_include_directories(mine_core PRIVATE ${MINE_CGL_SHADERC_INCLUDE_DIRS})
  target_link_libraries(mine_core PRIVATE ${CMAKE_DL_LIBS})
endif()
target_sources(mine_core PRIVATE src/platform/ui_gpu.cpp src/platform/ui_gpu_bridge.cpp src/platform/rect_draw.cpp src/platform/rect_lowering.cpp)
target_compile_options(mine_core PRIVATE $<$<COMPILE_LANGUAGE:CXX>:-Wall;-Wextra;-Wpedantic;-Werror=return-type>)
add_executable(mine src/launcher/main.cpp)
target_link_libraries(mine PRIVATE mine_core)
target_sources(mine_core PRIVATE src/bridge/file_reference.cpp)
add_executable(mine-file-reference-broker src/launcher/file_reference_broker.cpp)
target_include_directories(mine-file-reference-broker PRIVATE src/bridge)
target_link_libraries(mine-file-reference-broker PRIVATE Threads::Threads)
target_compile_options(mine-file-reference-broker PRIVATE -Wall -Wextra -Wpedantic -Werror=return-type)
set_target_properties(mine-file-reference-broker PROPERTIES RUNTIME_OUTPUT_DIRECTORY "${CMAKE_BINARY_DIR}/bin")
target_compile_definitions(mine_core PRIVATE "MINE_FILE_REFERENCE_BROKER_PATH=\"$<TARGET_FILE:mine-file-reference-broker>\"")
add_dependencies(mine mine-file-reference-broker)
install(TARGETS mine-file-reference-broker RUNTIME DESTINATION bin)
include(cmake/syscall-dispatch.cmake)
include(cmake/xar.cmake)
target_link_options(mine PRIVATE "LINKER:--exclude-libs,libfreetype.a:libmine_harfbuzz.a")
target_link_options(mine PRIVATE "LINKER:--exclude-libs,libcurl.a:libmbedtls.a:libmbedx509.a:libmbedcrypto.a")
set_target_properties(mine PROPERTIES RUNTIME_OUTPUT_DIRECTORY "${CMAKE_BINARY_DIR}/bin")
include(cmake/video.cmake)
include(cmake/soundanalysis.cmake)
# Independently authored Metal compiler/runtime; host OSS dependencies only.
add_subdirectory(experimental/metal)
target_sources(mine_core PRIVATE src/bridge/metal.cpp)
target_sources(mine_core PRIVATE src/bridge/commoncrypto.cpp src/platform/secret.cpp src/platform/trust.cpp)
target_sources(mine_core PRIVATE src/bridge/markdown.cpp)
pkg_check_modules(MINE_MARKDOWN QUIET IMPORTED_TARGET libcmark-gfm)
if(TARGET PkgConfig::MINE_MARKDOWN)
  target_compile_definitions(mine_core PRIVATE MINE_HAVE_CMARK=1)
  target_link_libraries(mine_core PRIVATE PkgConfig::MINE_MARKDOWN)
endif()
find_library(MINE_LAPACK NAMES lapack liblapack.so.3 REQUIRED)
find_library(MINE_BLAS NAMES blas libblas.so.3 REQUIRED)
target_sources(mine_core PRIVATE src/bridge/lapack.cpp)
target_link_libraries(mine_core PRIVATE "${MINE_LAPACK}" "${MINE_BLAS}")
target_sources(mine_core PRIVATE src/bridge/javascriptcore.cpp src/bridge/ldap.cpp src/bridge/opencl.cpp)
target_sources(mine_core PRIVATE src/bridge/gss.cpp src/platform/asset_reader.cpp src/platform/asset_export.cpp)
target_sources(mine_core PRIVATE src/platform/speech_recognition.cpp)
target_link_libraries(mine_core PRIVATE ${CMAKE_DL_LIBS})
target_link_libraries(mine_core PRIVATE PkgConfig::MINE_SECRET PkgConfig::MINE_GSS)
target_include_directories(mine_core PRIVATE "${CMAKE_SOURCE_DIR}/experimental/metal/include" "${MINE_DRM_INCLUDE}")
target_link_libraries(mine_core PRIVATE mine_vk mine_msl mine_gfx mine_metallib)
set_property(TARGET mine APPEND PROPERTY INSTALL_RPATH "$ORIGIN/../${CMAKE_INSTALL_LIBDIR}")

set(MINE_GUEST_CLANG "" CACHE FILEPATH "LLVM Clang for Mach-O guest compilation")
set(MINE_GUEST_LD "" CACHE FILEPATH "LLVM Mach-O linker (ld64.lld)")
set(MINE_GUEST_AR "" CACHE FILEPATH "LLVM Darwin archive builder (llvm-ar)")
set(MINE_GUEST_RESOURCE_DIR "" CACHE PATH "Source-built Clang builtin header directory")
set(MINE_ZLIB_SOURCE "${CMAKE_SOURCE_DIR}/.cache/sources/zlib-51b7f2abdade71cd9bb0e7a373ef2610ec6f9daf" CACHE PATH "Locked guest zlib source")
if(NOT EXISTS "${MINE_ZLIB_SOURCE}/zlib.h")
  message(FATAL_ERROR "Run python3 tools/fetch_sources.py zlib first")
endif()
file(GLOB ZLIB_INPUTS CONFIGURE_DEPENDS "${MINE_ZLIB_SOURCE}/*.c" "${MINE_ZLIB_SOURCE}/*.h")
set(MINE_LZFSE_SOURCE "${CMAKE_SOURCE_DIR}/.cache/sources/lzfse-e634ca58b4821d9f3d560cdc6df5dec02ffc93fd")
if(NOT EXISTS "${MINE_LZFSE_SOURCE}/src/lzfse.h")
  message(FATAL_ERROR "Prepare the guest Compression codec with python3 tools/fetch_sources.py lzfse")
endif()
file(GLOB LZFSE_INPUTS CONFIGURE_DEPENDS "${MINE_LZFSE_SOURCE}/src/*.c" "${MINE_LZFSE_SOURCE}/src/*.h")
set(MINE_APFS_SOURCE "${CMAKE_SOURCE_DIR}/.cache/sources/apfs-fuse-66b86bd525e8cb90f9012543be89b1f092b75cf3")
if(NOT EXISTS "${MINE_APFS_SOURCE}/apfsfuse/ApfsFuse.cpp")
  message(FATAL_ERROR "Prepare the read-only APFS image driver with python3 tools/fetch_sources.py apfs-fuse")
endif()
include(cmake/ApfsImageDriver.cmake)
set(MINE_BZIP2_SOURCE "${CMAKE_SOURCE_DIR}/.cache/sources/bzip2-1.0.8" CACHE PATH "Locked bzip2 source")
if(NOT EXISTS "${MINE_BZIP2_SOURCE}/bzlib.c")
  message(FATAL_ERROR "Run python3 tools/fetch_sources.py bzip2 first")
endif()
file(GLOB BZIP2_INPUTS CONFIGURE_DEPENDS "${MINE_BZIP2_SOURCE}/*.c" "${MINE_BZIP2_SOURCE}/*.h")
set(MINE_EXPAT_SOURCE "${CMAKE_SOURCE_DIR}/.cache/sources/expat-2.10.0" CACHE PATH "Locked guest Expat source")
if(NOT EXISTS "${MINE_EXPAT_SOURCE}/lib/xmlparse.c")
  message(FATAL_ERROR "Run python3 tools/fetch_sources.py expat first")
endif()
file(GLOB EXPAT_INPUTS CONFIGURE_DEPENDS "${MINE_EXPAT_SOURCE}/lib/*.c" "${MINE_EXPAT_SOURCE}/lib/*.h")
set(MINE_LIBXML2_SOURCE "${CMAKE_SOURCE_DIR}/.cache/sources/libxml2-2.15.4" CACHE PATH "Locked guest libxml2 source")
if(NOT EXISTS "${MINE_LIBXML2_SOURCE}/parser.c")
  message(FATAL_ERROR "Run python3 tools/fetch_sources.py libxml2 first")
endif()
file(GLOB_RECURSE LIBXML2_HEADERS CONFIGURE_DEPENDS "${MINE_LIBXML2_SOURCE}/include/*.h" "${MINE_LIBXML2_SOURCE}/include/*.h.in")
file(GLOB LIBXML2_SOURCES CONFIGURE_DEPENDS "${MINE_LIBXML2_SOURCE}/*.c" "${MINE_LIBXML2_SOURCE}/*.h")
set(MINE_MATH_SOURCE "${CMAKE_SOURCE_DIR}/.cache/sources/openlibm-9fbeafcd4f1b6ef6aa3946c1c8faead50f38a94d"
  CACHE PATH "Locked official OpenLibm source")
set(MINE_ICU_SOURCE "${CMAKE_SOURCE_DIR}/.cache/sources/ICU-c9613c452b84ab0bea6f86c40e914c406bbaef4a"
  CACHE PATH "Locked official Apple ICU source")
set(MINE_SQLITE_SOURCE "${CMAKE_SOURCE_DIR}/.cache/sources/sqlite-amalgamation-3490100"
  CACHE PATH "Locked official SQLite amalgamation")
foreach(SQLITE_FILE sqlite3.c sqlite3.h sqlite3ext.h)
  if(NOT EXISTS "${MINE_SQLITE_SOURCE}/${SQLITE_FILE}")
    message(FATAL_ERROR "Fetch the locked SQLite source with tools/fetch_sources.py sqlite first")
  endif()
  list(APPEND SQLITE_INPUTS "${MINE_SQLITE_SOURCE}/${SQLITE_FILE}")
endforeach()
if(NOT EXISTS "${MINE_ICU_SOURCE}/icuSources/common/ucnv.c")
  message(FATAL_ERROR "Fetch the locked ICU source with tools/fetch_sources.py icu first")
endif()
file(GLOB_RECURSE ICU_INPUTS CONFIGURE_DEPENDS "${MINE_ICU_SOURCE}/icuSources/*"
  "${CMAKE_SOURCE_DIR}/src/runtime/icu/include/*")
if(NOT EXISTS "${MINE_MATH_SOURCE}/src/e_pow.c")
  message(FATAL_ERROR "Fetch the locked OpenLibm source with tools/fetch_sources.py openlibm first")
endif()
file(GLOB_RECURSE MATH_INPUTS CONFIGURE_DEPENDS "${MINE_MATH_SOURCE}/src/*"
  "${MINE_MATH_SOURCE}/include/*" "${MINE_MATH_SOURCE}/amd64/*"
  "${MINE_MATH_SOURCE}/i387/*" "${MINE_MATH_SOURCE}/ld80/*" "${MINE_MATH_SOURCE}/bsdsrc/*")
set(MINE_LIBUNWIND_SOURCE "${CMAKE_SOURCE_DIR}/.cache/sources/llvm-project-llvmorg-20.1.8/libunwind"
  CACHE PATH "Locked official LLVM libunwind source")
set(MINE_LIBCXX_SOURCE "${CMAKE_SOURCE_DIR}/.cache/sources/llvm-project-llvmorg-20.1.8/libcxx"
  CACHE PATH "Locked official LLVM libc++ source and headers")
set(MINE_LIBCXXABI_SOURCE "${CMAKE_SOURCE_DIR}/.cache/sources/llvm-project-llvmorg-20.1.8/libcxxabi"
  CACHE PATH "Locked official LLVM libc++abi source")
set(MINE_COMPILER_RT_SOURCE "${CMAKE_SOURCE_DIR}/.cache/sources/llvm-project-llvmorg-20.1.8/compiler-rt"
  CACHE PATH "Locked official LLVM compiler-rt source")
set(MINE_APPLE_LIBC_SOURCE "${CMAKE_SOURCE_DIR}/.cache/sources/Libc-Libc-1439.141.1"
  CACHE PATH "Locked official Apple Libc error table source")
set(MINE_LIBC_COMMON_SOURCE "${CMAKE_SOURCE_DIR}/.cache/sources/llvm-project-llvmorg-20.1.8/libc"
  CACHE PATH "Locked LLVM libc common utility headers for libc++ charconv")
set(MINE_BLOCKS_SOURCE "${CMAKE_SOURCE_DIR}/.cache/sources/swift-corelibs-libdispatch-swift-6.1.2-RELEASE"
  CACHE PATH "Locked Swift Blocks runtime source")
set(MINE_DISPATCH_SOURCE "${CMAKE_SOURCE_DIR}/.cache/sources/swift-corelibs-libdispatch-swift-6.1.2-RELEASE"
  CACHE PATH "Locked official Swift libdispatch source")
set(MINE_OBJC_TRAMPOLINES_SOURCE "${CMAKE_SOURCE_DIR}/.cache/sources/objc4-objc4-818.2"
  CACHE PATH "Locked Apple objc4 trampoline assembly source")
set(MINE_OBJC_SOURCE "${CMAKE_SOURCE_DIR}/.cache/sources/objc4-objc4-818.2"
  CACHE PATH "Locked official Apple objc4 source")
set(MINE_DYLD_OBJC_SOURCE "${CMAKE_SOURCE_DIR}/.cache/sources/dyld-dyld-852.2"
  CACHE PATH "Locked official dyld ObjC build header")
if(NOT MINE_GUEST_CLANG)
  find_program(MINE_CLANG_PATH clang HINTS "${CMAKE_SOURCE_DIR}/.cache/llvm-build/bin" REQUIRED)
  set(MINE_GUEST_CLANG "${MINE_CLANG_PATH}")
endif()
if(NOT MINE_GUEST_LD)
  find_program(MINE_LD_PATH ld64.lld HINTS "${CMAKE_SOURCE_DIR}/.cache/llvm-build/bin" REQUIRED)
  set(MINE_GUEST_LD "${MINE_LD_PATH}")
endif()
if(NOT MINE_GUEST_RESOURCE_DIR)
  execute_process(COMMAND "${MINE_GUEST_CLANG}" -print-resource-dir
    OUTPUT_VARIABLE MINE_GUEST_RESOURCE_DIR OUTPUT_STRIP_TRAILING_WHITESPACE COMMAND_ERROR_IS_FATAL ANY)
endif()
if(NOT MINE_GUEST_AR)
  get_filename_component(MINE_CLANG_BIN "${MINE_GUEST_CLANG}" DIRECTORY)
  find_program(MINE_AR_PATH llvm-ar HINTS "${MINE_CLANG_BIN}" REQUIRED)
  set(MINE_GUEST_AR "${MINE_AR_PATH}")
endif()
set(MINE_PREPARED_ICU_SOURCE "${CMAKE_BINARY_DIR}/icu-source")
set(MINE_ICU_DATA "${CMAKE_BINARY_DIR}/icu-host/data/out/icudt53l.dat")
set(MINE_ICU_DATA_RECORD "${CMAKE_BINARY_DIR}/icu-host/mine-data-build.json")
add_custom_command(OUTPUT "${MINE_ICU_DATA}" "${MINE_ICU_DATA_RECORD}"
  COMMAND "${Python3_EXECUTABLE}" "${CMAKE_SOURCE_DIR}/tools/prepare_icu.py"
    --source "${MINE_ICU_SOURCE}" --prepared-source "${MINE_PREPARED_ICU_SOURCE}"
    --output "${CMAKE_BINARY_DIR}/icu-host" --clang "${MINE_GUEST_CLANG}"
    --resource-dir "${MINE_GUEST_RESOURCE_DIR}" --archiver "${MINE_GUEST_AR}"
  DEPENDS tools/prepare_icu.py tools/fetch_sources.py third_party/sources.lock.json
    third_party/recipes/icu.json third_party/patches/icu-mine-platform.patch
    third_party/patches/icu-japanese-reiwa.patch third_party/patches/icu-gendict-no-signal-logging.patch
    ${ICU_INPUTS} "${MINE_ICU_SOURCE}/license.html" "${MINE_GUEST_CLANG}" "${MINE_GUEST_AR}"
  VERBATIM)

file(GLOB MINE_VISION_DETECTOR_INPUT CONFIGURE_DEPENDS "${CMAKE_SOURCE_DIR}/.cache/downloads/efficientdet_lite0_detection.tflite")
option(MINE_BUILD_SWIFT_FOUNDATION "Build the bounded source Swift Foundation framework slice" OFF)
option(MINE_BUILD_SWIFT_DISPATCH "Build the licensed Darwin Swift Dispatch overlay over real ObjC dispatch" ${MINE_BUILD_SWIFT_FOUNDATION})
option(MINE_BUILD_SWIFT_ARM64_RUNTIME "Build source Swift for the ARM64 translated runtime" ON)
option(MINE_BUILD_SWIFT_ARM64_FOUNDATION "Build source Swift Foundation/CoreGraphics for the ARM64 translated runtime" ON)
option(MINE_BUILD_SWIFT_ARM64_SDK "Build the optional ARM Swift Dispatch and Combine providers" ON)
option(MINE_BUILD_SWIFTUI "Build the bounded source SwiftUI AppKit hosting profile" OFF)
option(MINE_BUILD_SWIFT_COMBINE "Build the real source Combine dataflow candidate; original Apple ABI unproved" OFF)
set(MINE_SWIFT_ARM64_HOSTING_DEFAULT OFF)
if(MINE_BUILD_SWIFTUI AND MINE_BUILD_SWIFT_COMBINE)
  set(MINE_SWIFT_ARM64_HOSTING_DEFAULT ON)
endif()
option(MINE_BUILD_SWIFT_ARM64_SWIFTUI "Build the tested source ARM SwiftUI AppKit hosting profile" ${MINE_SWIFT_ARM64_HOSTING_DEFAULT})
set(MINE_ARM64_CLANG "" CACHE FILEPATH "Clang with an ARM64 Mach-O target for the translated runtime")
if(NOT MINE_ARM64_CLANG)
  find_program(MINE_ARM64_HOST_CLANG NAMES clang)
  set(MINE_ARM64_CLANG "${MINE_ARM64_HOST_CLANG}")
endif()
if(MINE_ARM64_CLANG)
  execute_process(COMMAND "${MINE_ARM64_CLANG}" --print-targets OUTPUT_VARIABLE MINE_ARM64_TARGETS
    ERROR_QUIET RESULT_VARIABLE MINE_ARM64_CLANG_STATUS)
  if(NOT MINE_ARM64_CLANG_STATUS AND MINE_ARM64_TARGETS MATCHES "arm64 +-")
    set(MINE_ARM64_RUNTIME "${CMAKE_BINARY_DIR}/runtime/arm64")
    set(MINE_ARM64_LIBSYSTEM "${MINE_ARM64_RUNTIME}/usr/lib/libSystem.B.dylib")
    set(MINE_ARM64_BLOCKS "${MINE_ARM64_RUNTIME}/usr/lib/system/libsystem_blocks.dylib")
    set(MINE_ARM64_UNWIND "${MINE_ARM64_RUNTIME}/usr/lib/system/libunwind.dylib")
    set(MINE_ARM64_DISPATCH "${MINE_ARM64_RUNTIME}/usr/lib/system/libdispatch.dylib")
    set(MINE_ARM64_CXXABI "${MINE_ARM64_RUNTIME}/usr/lib/libc++abi.dylib")
    set(MINE_ARM64_CXX "${MINE_ARM64_RUNTIME}/usr/lib/libc++.1.dylib")
    set(MINE_ARM64_OBJC "${MINE_ARM64_RUNTIME}/usr/lib/libobjc.A.dylib")
    set(MINE_ARM64_OBJC_TRAMPOLINES "${MINE_ARM64_RUNTIME}/usr/lib/libobjc-trampolines.dylib")
    set(MINE_ARM64_ICONV "${MINE_ARM64_RUNTIME}/usr/lib/libiconv.2.dylib")
    set(MINE_ARM64_MATH "${MINE_ARM64_RUNTIME}/usr/lib/system/libsystem_m.dylib")
    set(MINE_ARM64_ZLIB "${MINE_ARM64_RUNTIME}/usr/lib/libz.1.dylib")
    set(MINE_ARM64_ICU "${MINE_ARM64_RUNTIME}/usr/lib/libicucore.A.dylib")
    set(MINE_ARM64_LIBXML2 "${MINE_ARM64_RUNTIME}/usr/lib/libxml2.2.dylib")
    set(MINE_ARM64_COREFOUNDATION "${MINE_ARM64_RUNTIME}/System/Library/Frameworks/CoreFoundation.framework/Versions/A/CoreFoundation")
    file(GLOB_RECURSE MINE_ARM64_LLVM_RUNTIME_INPUTS CONFIGURE_DEPENDS
      "${MINE_LIBUNWIND_SOURCE}/src/*" "${MINE_LIBUNWIND_SOURCE}/include/*"
      "${MINE_LIBCXXABI_SOURCE}/src/*" "${MINE_LIBCXXABI_SOURCE}/include/*"
      "${MINE_LIBCXX_SOURCE}/include/*" "${MINE_LIBCXX_SOURCE}/src/*")
    file(GLOB_RECURSE MINE_ARM64_OBJC_INPUTS CONFIGURE_DEPENDS
      "${MINE_OBJC_SOURCE}/runtime/*" "${MINE_DYLD_OBJC_SOURCE}/include/*"
      "${MINE_DISPATCH_SOURCE}/dispatch/*" "${MINE_DISPATCH_SOURCE}/os/*" src/runtime/objc/*)
    file(GLOB_RECURSE MINE_ARM64_DISPATCH_INPUTS CONFIGURE_DEPENDS
      "${MINE_DISPATCH_SOURCE}/src/*" "${MINE_DISPATCH_SOURCE}/private/*"
      "${MINE_DISPATCH_SOURCE}/cmake/*" "${MINE_DISPATCH_SOURCE}/xcodeconfig/*"
      "${MINE_LIBC_COMMON_SOURCE}/src/stdio/scanf_core/*" "${MINE_LIBC_COMMON_SOURCE}/src/stdlib/qsort*"
      "${MINE_LIBC_COMMON_SOURCE}/src/stdlib/bsearch.*" src/runtime/dispatch/include/*)
    file(GLOB_RECURSE MINE_ARM64_SDK_INPUTS CONFIGURE_DEPENDS
      "${CMAKE_SOURCE_DIR}/sdk/include/*")
    set(MINE_ARM64_SQLITE "${MINE_ARM64_RUNTIME}/usr/lib/libsqlite3.dylib")
    set(arm_manifest_tools tools/build_arm64_runtime.py tools/build_arm64_frameworks.py
      tools/build_frameworks.py tools/guest_versions.py)
    set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS ${arm_manifest_tools})
    execute_process(COMMAND "${Python3_EXECUTABLE}" "${CMAKE_SOURCE_DIR}/tools/build_arm64_runtime.py"
      --list-framework-images OUTPUT_VARIABLE arm_framework_images OUTPUT_STRIP_TRAILING_WHITESPACE
      COMMAND_ERROR_IS_FATAL ANY)
    string(REPLACE "\n" ";" arm_framework_images "${arm_framework_images}")
    set(MINE_ARM64_FRAMEWORK_OUTPUTS)
    set(MINE_ARM64_SWIFT_ARGS)
    set(MINE_ARM64_SWIFT_BOOTSTRAP)
    set(MINE_ARM64_BUILD_MANIFEST "${CMAKE_BINARY_DIR}/arm64-objects/build-manifest.json")
    if(MINE_BUILD_SWIFT_FOUNDATION AND MINE_BUILD_SWIFT_ARM64_RUNTIME AND MINE_BUILD_SWIFT_ARM64_FOUNDATION)
      set(MINE_ARM64_SWIFT_ARGS --stage-swift-frameworks)
      if(MINE_BUILD_SWIFT_ARM64_SWIFTUI)
        list(APPEND MINE_ARM64_SWIFT_ARGS --stage-coredata)
      endif()
    endif()
    set(MINE_ARM64_SWIFT_NETWORK OFF)
    if(MINE_ARM64_SWIFT_ARGS AND MINE_BUILD_SWIFT_DISPATCH AND MINE_BUILD_SWIFT_ARM64_SDK)
      set(MINE_ARM64_SWIFT_NETWORK ON)
      list(APPEND MINE_ARM64_SWIFT_ARGS --swift-network)
    endif()
    set(arm_framework_globs)
    foreach(image IN LISTS arm_framework_images)
      get_filename_component(name "${image}" NAME)
      if(MINE_ARM64_SWIFT_ARGS AND (name MATCHES "^(Foundation|CoreGraphics|AppKit)$" OR
          (MINE_BUILD_SWIFT_ARM64_SWIFTUI AND name STREQUAL "CoreData")))
        set(output "${CMAKE_BINARY_DIR}/arm64-objects/guest-bootstrap${image}")
        list(APPEND MINE_ARM64_SWIFT_BOOTSTRAP "${output}")
      else()
        set(output "${MINE_ARM64_RUNTIME}${image}")
      endif()
      if(NOT (MINE_ARM64_SWIFT_NETWORK AND name STREQUAL "Network"))
        list(APPEND MINE_ARM64_FRAMEWORK_OUTPUTS "${output}")
      endif()
      list(APPEND arm_framework_globs "${CMAKE_SOURCE_DIR}/src/frameworks/${name}/*")
    endforeach()
    file(GLOB_RECURSE MINE_ARM64_FRAMEWORK_INPUTS CONFIGURE_DEPENDS ${arm_framework_globs}
      src/text/*.hpp experimental/metal/include/*.h third_party/unicode-graphemes/*)
    set(MINE_ARM64_VECLIB "${MINE_ARM64_RUNTIME}/System/Library/Frameworks/Accelerate.framework/Versions/A/Frameworks/vecLib.framework/Versions/A")
    set(MINE_ARM64_RUNTIME_OUTPUTS "${MINE_ARM64_LIBSYSTEM}" "${MINE_ARM64_COREFOUNDATION}"
      "${MINE_ARM64_VECLIB}/libBLAS.dylib" "${MINE_ARM64_VECLIB}/libLAPACK.dylib"
      "${MINE_ARM64_BLOCKS}" "${MINE_ARM64_UNWIND}" "${MINE_ARM64_CXXABI}" "${MINE_ARM64_ICONV}"
      "${MINE_ARM64_OBJC}" "${MINE_ARM64_OBJC_TRAMPOLINES}" "${MINE_ARM64_CXX}" "${MINE_ARM64_DISPATCH}"
      "${MINE_ARM64_RUNTIME}/usr/lib/system/libxpc.dylib"
      "${MINE_ARM64_RUNTIME}/usr/lib/libmine_sysvipc.dylib"
      "${MINE_ARM64_RUNTIME}/usr/lib/system/libsystem_trace.dylib"
      "${MINE_ARM64_RUNTIME}/usr/lib/libbsm.0.dylib"
      "${MINE_ARM64_RUNTIME}/usr/lib/libpmenergy.dylib"
      "${MINE_ARM64_RUNTIME}/usr/lib/libpmsample.dylib"
      "${MINE_ARM64_RUNTIME}/usr/lib/libcurl.4.dylib" "${MINE_ARM64_RUNTIME}/usr/lib/libcurl.dylib"
      "${MINE_ARM64_RUNTIME}/usr/lib/libresolv.9.dylib" "${MINE_ARM64_RUNTIME}/usr/lib/libresolv.dylib"
      "${MINE_ARM64_RUNTIME}/usr/lib/libexpat.1.dylib"
      "${MINE_ARM64_MATH}" "${MINE_ARM64_RUNTIME}/usr/lib/libsandbox.1.dylib" "${MINE_ARM64_RUNTIME}/usr/lib/libcups.2.dylib" "${MINE_ARM64_RUNTIME}/usr/lib/libxar.1.dylib" "${MINE_ARM64_RUNTIME}/usr/lib/libbz2.1.0.dylib" "${MINE_ARM64_RUNTIME}/usr/lib/libcompression.dylib" "${MINE_ARM64_ZLIB}" "${MINE_ARM64_ICU}" "${MINE_ARM64_LIBXML2}"
      "${MINE_ARM64_SQLITE}" "${MINE_ARM64_RUNTIME}/usr/bin/security"
      "${MINE_ARM64_RUNTIME}/usr/bin/hdiutil" "${MINE_ARM64_RUNTIME}/usr/sbin/ioreg"
      "${MINE_ARM64_RUNTIME}/usr/bin/sw_vers"
      "${MINE_ARM64_BUILD_MANIFEST}" ${MINE_ARM64_FRAMEWORK_OUTPUTS})
    if(NOT MINE_ARM64_SWIFT_NETWORK)
      list(APPEND MINE_ARM64_RUNTIME_OUTPUTS "${MINE_ARM64_RUNTIME}/usr/lib/libnetwork.dylib")
    endif()
    list(REMOVE_DUPLICATES MINE_ARM64_RUNTIME_OUTPUTS)
    add_custom_command(OUTPUT ${MINE_ARM64_RUNTIME_OUTPUTS}
      COMMAND "${Python3_EXECUTABLE}" "${CMAKE_SOURCE_DIR}/tools/build_arm64_runtime.py"
        --clang "${MINE_ARM64_CLANG}" --linker "${MINE_GUEST_LD}" --root "${CMAKE_SOURCE_DIR}"
        --objects "${CMAKE_BINARY_DIR}/arm64-objects" --runtime "${MINE_ARM64_RUNTIME}"
        --blocks-source "${MINE_BLOCKS_SOURCE}" --libc-source "${MINE_LIBC_COMMON_SOURCE}"
        --apple-libc-source "${MINE_APPLE_LIBC_SOURCE}"
        --libunwind-source "${MINE_LIBUNWIND_SOURCE}" --libcxx-source "${MINE_LIBCXX_SOURCE}"
        --libcxxabi-source "${MINE_LIBCXXABI_SOURCE}" --compiler-rt-source "${MINE_COMPILER_RT_SOURCE}"
        --objc-source "${MINE_OBJC_SOURCE}" --dyld-objc-source "${MINE_DYLD_OBJC_SOURCE}"
        --dispatch-source "${MINE_DISPATCH_SOURCE}" --trampolines-source "${MINE_OBJC_TRAMPOLINES_SOURCE}"
        --math-source "${MINE_MATH_SOURCE}" --zlib-source "${MINE_ZLIB_SOURCE}" --bzip2-source "${MINE_BZIP2_SOURCE}"
        --curl-source "${MINE_CURL_SOURCE}" --mbedtls-source "${MINE_MBEDTLS_SOURCE}"
        --icu-source "${MINE_PREPARED_ICU_SOURCE}" --icu-data "${MINE_ICU_DATA}"
        --libxml2-source "${MINE_LIBXML2_SOURCE}" --expat-source "${MINE_EXPAT_SOURCE}" ${MINE_ARM64_SWIFT_ARGS}
      DEPENDS tools/build_arm64_runtime.py tools/build_arm64_frameworks.py tools/build_frameworks.py
        tools/build_guest_veclib.py
        src/runtime/objc/block_callbacks_arm64.S third_party/patches/objc4-arm64-static-block-callbacks.patch
        tools/build_guest.py tools/guest_versions.py tools/prepare_objc.py tools/prepare_dispatch.py
        tools/prepare_vision_detector.py third_party/recipes/vision-efficientdet.json
        third_party/licenses/YAMNet-Apache-2.0.txt ${MINE_VISION_DETECTOR_INPUT}
        tools/build_security.py third_party/recipes/mbedtls-security.json ${SECURITY_MBEDTLS_INPUTS}
        tools/build_curl.py third_party/recipes/curl.json third_party/recipes/mbedtls.json
        third_party/recipes/curl-guest.json third_party/patches/curl-mine-guest-posix.patch
        "${MINE_CURL_SOURCE}/COPYING" "${MINE_MBEDTLS_SOURCE}/LICENSE" ${CURL_GUEST_INPUTS}
        src/libraries/resolver/resolver.c
        src/runtime/tools/security.m
        src/runtime/tools/hdiutil.m src/runtime/tools/ioreg.m src/runtime/tools/sw_vers.c
        src/runtime/bsm/AuditToken.c src/runtime/pmenergy/MachTime.c src/runtime/pmsample/ProcessSample.c
        src/runtime/math/darwin_fenv_arm64.c src/runtime/math/darwin_exp10.c src/runtime/math/darwin_long_double.c
        third_party/recipes/openlibm.json ${MATH_INPUTS} third_party/recipes/bzip2.json ${BZIP2_INPUTS} third_party/recipes/zlib.json ${ZLIB_INPUTS} third_party/recipes/lzfse.json ${LZFSE_INPUTS}
        "${MINE_ICU_DATA}" "${MINE_ICU_DATA_RECORD}"
        tools/prepare_libxml2.py third_party/recipes/libxml2-guest.json third_party/licenses/libxml2.txt
        "${MINE_LIBXML2_SOURCE}/Copyright" ${LIBXML2_HEADERS} ${LIBXML2_SOURCES}
        third_party/recipes/expat.json third_party/licenses/Expat.txt "${MINE_EXPAT_SOURCE}/COPYING" ${EXPAT_INPUTS}
        third_party/recipes/sqlite.json ${SQLITE_INPUTS}
        src/arm64/guest_libsystem.c src/arm64/guest_accounts.c src/system/group_enum.c src/arm64/guest_entry.S
        src/blocks/atexit_blocks.c
        src/arm64/guest_jump.S src/arm64/guest_context.c src/arm64/guest_context.S src/system/setjmp.c
        src/arm64/guest_calendar.c src/system/calendar_text.inc src/arm64/guest_directory.c
        src/arm64/guest_filesystem.c src/system/realpath_extended.c src/system/removefile.c src/system/thermal.c
        src/arm64/guest_xml.c src/system/xml.c
        src/arm64/guest_corefoundation.c src/frameworks/CoreFoundation/CFEpoch.c src/runtime/iconv/iconv.c
        src/arm64/guest_pthread.c src/arm64/guest_stdio.cpp src/arm64/guest_sort.cpp src/arm64/guest_mach.c src/arm64/guest_malloc.c
        src/system/purgeable_malloc.c
        src/system/mach_error.inc src/system/mach_message.inc src/system/kqueue.c src/system/mig.c src/system/ndr.c
        sdk/include/mach/message.h
        src/system/host_exception.c src/system/scandir.c src/system/syscall.c
        src/system/allocation_log.h src/system/allocation_log.inc src/system/allocation_zone_snapshot.inc
        src/arm64/guest_sockets.c src/system/ifaddrs.c src/system/host_errors.c
        src/arm64/guest_locale.c src/arm64/guest_schedule.c src/arm64/guest_platform.c
        src/system/wide_ctype.inc src/system/wide_lines.c src/system/wide_printf.c
        src/arm64/guest_sysctl.c src/system/sysctl.c src/system/guest_identity.c
        src/system/fortify.c src/system/fmtcheck.c src/system/stdlib_numeric.c src/system/random48.c src/system/dirname.c
        "${MINE_APPLE_LIBC_SOURCE}/gen/FreeBSD/fmtcheck.c"
        src/system/runes.c src/system/locale_queries.c src/system/mach_semaphore.c src/system/thread_switch.c
        src/system/mach_thread_control.c
        src/runtime/compression/compression.c src/runtime/xar/xar.c ${MINE_SYSVIPC_INPUTS}
        src/arm64/guest_lines.c src/arm64/guest_workspace.c src/system/exec_list.c
        src/system/fgetln.c src/system/stream_line_buffer.h
        src/system/mounts.c src/system/dnssd.c src/system/dnssd_nat.c ${MINE_NATPMP_INPUTS}
        src/arm64/guest_arch.c src/arm64/guest_mach_bootstrap.c
        ${arm_manifest_tools} ${MINE_ARM64_FRAMEWORK_INPUTS} tools/build_graphemes.py tools/build_suffixes.py
        third_party/recipes/unicode-graphemes.json third_party/recipes/public-suffix-list.json
        src/system/windows.c src/system/ui_gpu.c src/system/fonts.c src/system/font_data.c
        src/system/opengl.c src/system/sound.c src/system/status.c src/system/pdf.c src/system/office.c
        src/system/pasteboard.c src/system/displays.c src/system/app_discovery.c
        src/system/decode.c src/system/encode.c src/system/capture.c src/system/iokit.c src/system/power.c src/system/network_state.c
        src/system/web.c
      src/system/common_sha.c src/system/kdebug.c src/system/syslog.c src/system/catalog.c
      src/runtime/oslog/Notify.c src/runtime/oslog/Log.m src/runtime/oslog/ASL.c
      src/runtime/xpc/Objects.m src/runtime/xpc/ObjectsInternal.h
      src/runtime/xpc/Connection.m src/runtime/xpc/Wire.m src/runtime/xpc/Wire.h
      sdk/include/xpc/xpc.h sdk/include/mine/xpc_transport.h
      sdk/include/mine/workspace_abi.h sdk/include/mine/task_abi.h
      sdk/include/mine/netservice_abi.h sdk/include/mine/file_acl.h
      sdk/include/mine/file_security.h sdk/include/mine/acl_wire.h sdk/include/sys/acl.h
      sdk/include/mine/distributed_abi.h src/system/acl.c src/system/file_security.c
      sdk/include/mine/network_state_abi.h sdk/include/mine/http_abi.h
        sdk/include/locale.h sdk/include/xlocale.h sdk/include/mine/thread_abi.h
        src/system/aligned_alloc.c src/system/arc4random.c src/system/clocks.c
        src/system/random.c src/system/uuid.c sdk/include/uuid/uuid.h src/system/membership.c sdk/include/membership.h
        src/system/diagnostics.c src/system/error_strings.c src/system/err.c src/system/mach_time.c src/system/osatomic.c
        src/system/dispatch_backend.c src/system/dispatch_support.c src/system/fcntl.c src/system/terminal.c
        src/system/markdown.c
        src/system/file_attributes.c src/system/file_flags.c src/system/file_times.c src/system/file_transfer.c src/system/fts.c src/system/posix_memory.c src/system/process_services.c src/system/searchfs.c src/system/xattr.c
        sdk/include/sys/attr.h sdk/include/sys/fsgetpath.h
        sdk/include/sys/mount.h sdk/include/utime.h
        src/system/raise.c src/system/semaphore.c src/system/signals.c
        sdk/include/mine/dispatch_linux.h sdk/include/signal.h sdk/include/semaphore.h
        sdk/include/sys/socket.h sdk/include/sys/time.h
        src/system/pthread_sync.c src/system/pthread_attr.c src/system/pthread_attr.h src/system/unfair_lock.c
        src/system/glob.c ${MINE_GLOB_INPUTS}
        src/runtime/objc/include/System/pthread_machdep.h
        src/system/strings.c src/system/dyld.c src/system/backtrace.c src/system/word_compat.c src/system/legacy_services.c src/system/ethernet.c
        sdk/include/string.h sdk/include/strings.h sdk/include/wchar.h sdk/include/sys/_types/_mbstate_t.h
        sdk/include/execinfo.h
        sdk/include/mach-o/dyld_priv.h sdk/include/mach-o/getsect.h sdk/include/mine/unwind_abi.h
        sdk/include/CoreFoundation/CFBase.h sdk/include/CoreFoundation/CFDate.h sdk/include/CoreFoundation/CFString.h
        sdk/include/CoreFoundation/CFData.h sdk/include/mine/guest_identity.h sdk/include/mine/system.h
        sdk/include/fcntl.h sdk/include/assert.h sdk/include/dlfcn.h sdk/include/stdio.h sdk/include/time.h sdk/include/iconv.h
        sdk/include/errno.h sdk/include/fenv.h sdk/include/math.h sdk/include/pthread.h sdk/include/mine/thread_abi.h
        sdk/include/mach/mach.h sdk/include/mach/vm_param.h sdk/include/mach/arm/thread_status.h
        sdk/include/sys/stat.h sdk/include/mine/file_abi.h sdk/include/malloc/malloc.h sdk/include/unistd.h
        "${MINE_LIBC_COMMON_SOURCE}/src/stdio/printf_core/printf_main.cpp"
        "${MINE_LIBC_COMMON_SOURCE}/src/stdio/printf_core/writer.cpp"
        "${MINE_LIBC_COMMON_SOURCE}/src/stdio/printf_core/converter.cpp"
        "${MINE_LIBC_COMMON_SOURCE}/src/stdio/vsnprintf.cpp"
        "${MINE_LIBC_COMMON_SOURCE}/src/stdio/vasprintf.cpp"
        "${MINE_LIBC_COMMON_SOURCE}/src/stdio/vsscanf.cpp"
        "${MINE_LIBC_COMMON_SOURCE}/src/errno/libc_errno.cpp"
        "${MINE_LIBC_COMMON_SOURCE}/src/__support/StringUtil/error_to_string.cpp"
        src/support/crash_annotations.c sdk/include/CrashReporterClient.h
        third_party/recipes/libunwind.json third_party/recipes/libcxxabi.json
        third_party/recipes/libcxx-headers.json third_party/recipes/compiler-rt-c-personality.json
        third_party/recipes/libcxx.json src/runtime/cxx/type_descriptor.cpp src/runtime/cxx/wstring.cpp
        "${MINE_APPLE_LIBC_SOURCE}/gen/errlst.c"
        "${MINE_APPLE_LIBC_SOURCE}/gen/nftw.c" sdk/include/ftw.h
        "${MINE_APPLE_LIBC_SOURCE}/gen/FreeBSD/readpassphrase.c" sdk/include/readpassphrase.h
        "${MINE_APPLE_LIBC_SOURCE}/stdlib/FreeBSD/getopt.c"
        "${MINE_APPLE_LIBC_SOURCE}/stdlib/FreeBSD/getopt_long.c"
        "${MINE_APPLE_LIBC_SOURCE}/stdlib/FreeBSD/random.c"
        "${MINE_APPLE_LIBC_SOURCE}/stdlib/FreeBSD/strhash.c" "${MINE_APPLE_LIBC_SOURCE}/include/strhash.h"
        "${MINE_APPLE_LIBC_SOURCE}/net/FreeBSD/inet_net_ntop.c"
        "${MINE_APPLE_LIBC_SOURCE}/net/FreeBSD/inet_net_pton.c"
        "${MINE_APPLE_LIBC_SOURCE}/fbsdcompat/port_before.h" "${MINE_APPLE_LIBC_SOURCE}/fbsdcompat/port_after.h"
        src/runtime/bsd/arpa/nameser.h
        third_party/recipes/apple-libc-errors.json src/runtime/bsd/bsd_compat.h
        "${MINE_APPLE_LIBC_SOURCE}/stdlib/FreeBSD/tsearch.c" "${MINE_APPLE_LIBC_SOURCE}/stdlib/FreeBSD/tfind.c"
        "${MINE_APPLE_LIBC_SOURCE}/stdlib/FreeBSD/tdelete.c" "${MINE_APPLE_LIBC_SOURCE}/stdlib/FreeBSD/twalk.c"
        tools/build_cups.py src/runtime/cups/tls.c third_party/recipes/cups.json third_party/recipes/quirc.json third_party/patches/cups-no-dnssd-queues.patch
        third_party/sources.lock.json third_party/patches/objc4-mine-platform.patch
        third_party/patches/llvm-libc-mine-scanf.patch
        third_party/recipes/objc4.json third_party/recipes/dyld-objc-header.json
        third_party/recipes/objc-trampolines.json src/blocks/nsblock.mm
        "${MINE_OBJC_SOURCE}/unexported_symbols"
        "${MINE_OBJC_TRAMPOLINES_SOURCE}/runtime/objc-blocktramps-arm64.s"
        ${MINE_ARM64_OBJC_INPUTS}
        ${MINE_ARM64_DISPATCH_INPUTS}
        ${MINE_ARM64_SDK_INPUTS}
        third_party/recipes/libdispatch.json
        third_party/patches/libdispatch-mine-platform.patch third_party/patches/libdispatch-mine-events.patch
        third_party/patches/libdispatch-mine-mach-send.patch third_party/patches/libdispatch-mine-resources.patch third_party/patches/libdispatch-mine-serial-executor.patch
        ${MINE_ARM64_LLVM_RUNTIME_INPUTS}
        "${MINE_COMPILER_RT_SOURCE}/lib/builtins/gcc_personality_v0.c"
        "${MINE_COMPILER_RT_SOURCE}/lib/builtins/int_util.c"
        "${MINE_COMPILER_RT_SOURCE}/lib/builtins/atomic.c"
        "${MINE_COMPILER_RT_SOURCE}/lib/builtins/assembly.h" third_party/recipes/compiler-rt-integer.json
        third_party/recipes/blocks.json "${MINE_BLOCKS_SOURCE}/src/BlocksRuntime/runtime.c"
        "${MINE_BLOCKS_SOURCE}/src/BlocksRuntime/data.c" "${MINE_BLOCKS_SOURCE}/src/BlocksRuntime/Block.h"
        "${MINE_BLOCKS_SOURCE}/src/BlocksRuntime/Block_private.h"
        "${MINE_ARM64_CLANG}" "${MINE_GUEST_LD}" VERBATIM)
    set(MINE_ARM64_NCURSES "${MINE_ARM64_RUNTIME}/usr/lib/libncurses.5.4.dylib"
      "${MINE_ARM64_RUNTIME}/usr/lib/libpanel.5.4.dylib")
    add_custom_command(OUTPUT ${MINE_ARM64_NCURSES}
      BYPRODUCTS "${MINE_ARM64_RUNTIME}/usr/lib/libncurses.5.dylib"
        "${MINE_ARM64_RUNTIME}/usr/lib/libncurses.dylib" "${MINE_ARM64_RUNTIME}/usr/lib/libcurses.dylib"
        "${MINE_ARM64_RUNTIME}/usr/lib/libtermcap.dylib" "${MINE_ARM64_RUNTIME}/usr/lib/libpanel.dylib"
      COMMAND "${Python3_EXECUTABLE}" "${CMAKE_SOURCE_DIR}/tools/build_guest_ncurses.py"
        --root "${CMAKE_SOURCE_DIR}" --build "${CMAKE_BINARY_DIR}/ncurses-guest-arm64"
        --runtime "${MINE_ARM64_RUNTIME}" --clang "${MINE_ARM64_CLANG}"
        --linker "${MINE_GUEST_LD}" --archiver "${MINE_GUEST_AR}"
      DEPENDS "${MINE_ARM64_LIBSYSTEM}" tools/build_guest_ncurses.py tools/fetch_sources.py
        third_party/sources.lock.json third_party/recipes/apple-ncurses.json
      VERBATIM)
    set(MINE_ARM64_LIBEDIT "${MINE_ARM64_RUNTIME}/usr/lib/libedit.3.dylib")
    add_custom_command(OUTPUT "${MINE_ARM64_LIBEDIT}"
      BYPRODUCTS "${MINE_ARM64_RUNTIME}/usr/lib/libedit.dylib"
        "${MINE_ARM64_RUNTIME}/usr/lib/libedit.2.dylib" "${MINE_ARM64_RUNTIME}/usr/lib/libedit.3.0.dylib"
      COMMAND "${Python3_EXECUTABLE}" "${CMAKE_SOURCE_DIR}/tools/build_guest_libedit.py"
        --root "${CMAKE_SOURCE_DIR}" --build "${CMAKE_BINARY_DIR}/libedit-guest-arm64"
        --runtime "${MINE_ARM64_RUNTIME}" --curses-include "${CMAKE_BINARY_DIR}/ncurses-guest-arm64/include"
        --clang "${MINE_ARM64_CLANG}" --linker "${MINE_GUEST_LD}"
      DEPENDS ${MINE_ARM64_NCURSES} tools/build_guest_libedit.py tools/fetch_sources.py tools/guest_versions.py
        third_party/sources.lock.json third_party/recipes/apple-libedit.json third_party/libedit/exports.list
      VERBATIM)
    include(cmake/guest_lzma.cmake)
    mine_guest_lzma(arm64 "${MINE_ARM64_RUNTIME}" "${MINE_ARM64_CLANG}" "${MINE_ARM64_LIBSYSTEM}")
    add_custom_target(mine_arm64_runtime ALL DEPENDS ${MINE_ARM64_RUNTIME_OUTPUTS}
      ${MINE_ARM64_NCURSES} "${MINE_ARM64_LIBEDIT}" "${MINE_GUEST_LZMA}")
    add_dependencies(mine mine_arm64_runtime)
  endif()
endif()
file(GLOB_RECURSE GUEST_INPUTS CONFIGURE_DEPENDS sdk/* src/runtime/bsm/*.c src/runtime/xpc/*.m src/runtime/xpc/*.h src/runtime/oslog/*.m src/runtime/oslog/*.c src/runtime/pmenergy/*.c src/runtime/pmsample/*.c src/runtime/mobilegestalt/*.c src/runtime/tools/*.m src/runtime/tools/*.c src/system/*.c src/system/*.inc src/system/*.S src/frameworks/*.c src/frameworks/*.m src/frameworks/*.mm src/frameworks/*.h src/frameworks/*.hpp src/frameworks/*.S src/frameworks/*.inc src/text/*.hpp tests/abi/* tests/loader/unixthread_fixture.py tests/integration/cfrunloop_probe.c tests/loader/guest/*)
file(GLOB GRAPHEME_INPUTS CONFIGURE_DEPENDS third_party/unicode-graphemes/*.txt)
set(MINE_GRAPHEME_HEADER "${CMAKE_BINARY_DIR}/framework-tables/MineGraphemeProperties.hpp")
add_custom_command(OUTPUT "${MINE_GRAPHEME_HEADER}"
  COMMAND "${Python3_EXECUTABLE}" "${CMAKE_SOURCE_DIR}/tools/build_graphemes.py"
    --root "${CMAKE_SOURCE_DIR}" --build "${CMAKE_BINARY_DIR}"
  DEPENDS tools/build_graphemes.py third_party/recipes/unicode-graphemes.json ${GRAPHEME_INPUTS}
  VERBATIM)
target_sources(mine_core PRIVATE "${MINE_GRAPHEME_HEADER}")
target_include_directories(mine_core PRIVATE "${CMAKE_BINARY_DIR}/framework-tables")
if(NOT EXISTS "${MINE_OBJC_SOURCE}/runtime/NSObject.mm" OR
   NOT EXISTS "${MINE_DYLD_OBJC_SOURCE}/include/objc-shared-cache.h")
  message(FATAL_ERROR "Fetch locked objc4 and dyld headers with tools/fetch_sources.py objc4 first")
endif()
file(GLOB_RECURSE OBJC_INPUTS CONFIGURE_DEPENDS "${MINE_OBJC_SOURCE}/runtime/*"
  "${MINE_OBJC_SOURCE}/objc.xcodeproj/*" "${MINE_DYLD_OBJC_SOURCE}/include/*" src/runtime/objc/*)
list(APPEND OBJC_INPUTS "${MINE_OBJC_SOURCE}/markgc.cpp" "${MINE_OBJC_SOURCE}/unexported_symbols")
if(NOT EXISTS "${MINE_LIBUNWIND_SOURCE}/src/libunwind.cpp" OR
   NOT EXISTS "${MINE_LIBCXX_SOURCE}/include/__config" OR
   NOT EXISTS "${MINE_LIBCXXABI_SOURCE}/src/cxa_exception.cpp")
  message(FATAL_ERROR "Fetch the locked LLVM sources with tools/fetch_sources.py llvm first")
endif()
if(NOT EXISTS "${MINE_COMPILER_RT_SOURCE}/lib/builtins/divti3.c" OR
   NOT EXISTS "${MINE_LIBC_COMMON_SOURCE}/src/__support/FPUtil/FPBits.h" OR
   NOT EXISTS "${MINE_APPLE_LIBC_SOURCE}/gen/errlst.c" OR
   NOT EXISTS "${MINE_APPLE_LIBC_SOURCE}/gen/nftw.c")
  message(FATAL_ERROR "Fetch the locked llvm and apple-libc source components first")
endif()
file(GLOB_RECURSE UNWIND_INPUTS CONFIGURE_DEPENDS "${MINE_LIBUNWIND_SOURCE}/src/*" "${MINE_LIBUNWIND_SOURCE}/include/*")
file(GLOB_RECURSE C_SUPPORT_INPUTS CONFIGURE_DEPENDS "${MINE_COMPILER_RT_SOURCE}/lib/builtins/*")
if(NOT EXISTS "${MINE_BLOCKS_SOURCE}/src/BlocksRuntime/runtime.c")
  message(FATAL_ERROR "Fetch the locked Swift Blocks source with tools/fetch_sources.py blocks first")
endif()
file(GLOB BLOCKS_INPUTS CONFIGURE_DEPENDS "${MINE_BLOCKS_SOURCE}/src/BlocksRuntime/*")
if(NOT EXISTS "${MINE_DISPATCH_SOURCE}/src/queue.c")
  message(FATAL_ERROR "Fetch locked Swift libdispatch with tools/fetch_sources.py dispatch first")
endif()
file(GLOB_RECURSE DISPATCH_INPUTS CONFIGURE_DEPENDS "${MINE_DISPATCH_SOURCE}/src/*"
  "${MINE_DISPATCH_SOURCE}/dispatch/*" "${MINE_DISPATCH_SOURCE}/os/*"
  "${MINE_DISPATCH_SOURCE}/private/*" "${MINE_DISPATCH_SOURCE}/cmake/*"
  "${MINE_DISPATCH_SOURCE}/xcodeconfig/*" "${CMAKE_SOURCE_DIR}/src/runtime/dispatch/include/*")
if(NOT EXISTS "${MINE_OBJC_TRAMPOLINES_SOURCE}/runtime/objc-blocktramps-x86_64.s")
  message(FATAL_ERROR "Fetch the locked objc4 trampoline source with tools/fetch_sources.py objc-trampolines first")
endif()
file(GLOB_RECURSE CXX_INPUTS CONFIGURE_DEPENDS "${MINE_LIBCXX_SOURCE}/include/*"
  "${MINE_LIBCXX_SOURCE}/src/*" "${MINE_LIBCXX_SOURCE}/lib/*" "${MINE_LIBCXX_SOURCE}/vendor/llvm/*"
  "${MINE_LIBC_COMMON_SOURCE}/src/__support/*" "${MINE_LIBC_COMMON_SOURCE}/include/*"
  "${MINE_LIBCXXABI_SOURCE}/src/*" "${MINE_LIBCXXABI_SOURCE}/include/*")
file(GLOB LCMS_GUEST_INPUTS CONFIGURE_DEPENDS
  "${MINE_LCMS_SOURCE}/src/*.c" "${MINE_LCMS_SOURCE}/src/*.h" "${MINE_LCMS_SOURCE}/include/*.h")
set(MINE_GUEST_SWIFT_ARGS)
set(MINE_GUEST_SWIFT_BOOTSTRAP)
if(MINE_BUILD_SWIFT_FOUNDATION)
  set(MINE_GUEST_SWIFT_ARGS --stage-swift-frameworks)
  set(MINE_GUEST_SWIFT_BOOTSTRAP
    "${CMAKE_BINARY_DIR}/guest-bootstrap/System/Library/Frameworks/Foundation.framework/Versions/C/Foundation"
    "${CMAKE_BINARY_DIR}/guest-bootstrap/System/Library/Frameworks/CoreGraphics.framework/Versions/A/CoreGraphics"
    "${CMAKE_BINARY_DIR}/guest-bootstrap/System/Library/Frameworks/AppKit.framework/Versions/C/AppKit"
    "${CMAKE_BINARY_DIR}/guest-bootstrap/System/Library/Frameworks/CoreData.framework/Versions/A/CoreData"
    "${CMAKE_BINARY_DIR}/guest-bootstrap/System/Library/Frameworks/CloudKit.framework/Versions/A/CloudKit")
  if(MINE_BUILD_SWIFTUI OR MINE_BUILD_SWIFT_CONCURRENCY)
    list(APPEND MINE_GUEST_SWIFT_ARGS --stage-swift-coreml)
    list(APPEND MINE_GUEST_SWIFT_BOOTSTRAP
      "${CMAKE_BINARY_DIR}/guest-bootstrap/System/Library/Frameworks/CoreML.framework/Versions/A/CoreML")
  endif()
endif()
if(MINE_BUILD_SWIFT_DISPATCH)
  list(APPEND MINE_GUEST_SWIFT_ARGS --swift-network)
else()
  list(APPEND MINE_GUEST_SWIFT_BOOTSTRAP
    "${CMAKE_BINARY_DIR}/runtime/usr/lib/libnetwork.dylib"
    "${CMAKE_BINARY_DIR}/runtime/System/Library/Frameworks/Network.framework/Versions/A/Network")
endif()
add_custom_command(OUTPUT "${CMAKE_BINARY_DIR}/guest.stamp"
  BYPRODUCTS ${MINE_GUEST_SWIFT_BOOTSTRAP} "${CMAKE_BINARY_DIR}/runtime/usr/lib/libresolv.dylib"
    "${CMAKE_BINARY_DIR}/runtime/usr/lib/libmine_sysvipc.dylib"
  COMMAND "${Python3_EXECUTABLE}" "${CMAKE_SOURCE_DIR}/tools/build_guest.py"
    --build "${CMAKE_BINARY_DIR}" --clang "${MINE_GUEST_CLANG}" --linker "${MINE_GUEST_LD}"
    --archiver "${MINE_GUEST_AR}"
    --resource-dir "${MINE_GUEST_RESOURCE_DIR}"
    --libunwind-source "${MINE_LIBUNWIND_SOURCE}"
    --libcxx-source "${MINE_LIBCXX_SOURCE}" --libcxxabi-source "${MINE_LIBCXXABI_SOURCE}"
    --compiler-rt-source "${MINE_COMPILER_RT_SOURCE}" --apple-libc-source "${MINE_APPLE_LIBC_SOURCE}"
    --libc-common-source "${MINE_LIBC_COMMON_SOURCE}"
    --blocks-source "${MINE_BLOCKS_SOURCE}"
    --dispatch-source "${MINE_DISPATCH_SOURCE}"
    --objc-trampolines-source "${MINE_OBJC_TRAMPOLINES_SOURCE}"
    --objc-source "${MINE_OBJC_SOURCE}"
    --dyld-objc-source "${MINE_DYLD_OBJC_SOURCE}"
    --zlib-source "${MINE_ZLIB_SOURCE}"
    --expat-source "${MINE_EXPAT_SOURCE}"
    --libxml2-source "${MINE_LIBXML2_SOURCE}"
    --bzip2-source "${MINE_BZIP2_SOURCE}"
    --math-source "${MINE_MATH_SOURCE}"
    --icu-source "${MINE_ICU_SOURCE}"
    --prepared-icu-data-record "${MINE_ICU_DATA_RECORD}"
    --sqlite-source "${MINE_SQLITE_SOURCE}"
    --mbedtls-source "${MINE_MBEDTLS_SOURCE}"
    --curl-source "${MINE_CURL_SOURCE}"
    --lcms-source "${MINE_LCMS_SOURCE}"
    ${MINE_SOUNDANALYSIS_ARGS} ${MINE_GUEST_SWIFT_ARGS}
  # build_guest.py writes guest.stamp itself, backdated to the build start, so a
  # source edited while the build ran stays newer than the stamp. Touching it
  # here would undo that and let a concurrent edit be skipped on the next run.
  DEPENDS third_party/stb-image/stb_image.h third_party/stb-image/stb_image_write.h third_party/recipes/stb-image.json third_party/recipes/stb-image-write.json src/runtime/xar/xar.c src/runtime/iconv/iconv.c src/runtime/iconv/iconv.c src/libraries/resolver/resolver.c src/frameworks/CoreFoundation/exports.list src/frameworks/CoreServices/exports.list src/frameworks/DiskArbitration/exports.list src/frameworks/ImageIO/exports.list src/system/pthread_attr.h ${GUEST_INPUTS} ${UNWIND_INPUTS} ${CXX_INPUTS} ${C_SUPPORT_INPUTS} ${BLOCKS_INPUTS} ${DISPATCH_INPUTS} ${OBJC_INPUTS} ${MATH_INPUTS} ${ICU_INPUTS} ${MINE_NATPMP_INPUTS}
    ${MINE_GLOB_INPUTS}
    "${MINE_APPLE_LIBC_SOURCE}/gen/errlst.c" ${MINE_SYSVIPC_INPUTS}
    "${MINE_APPLE_LIBC_SOURCE}/gen/nftw.c" sdk/include/ftw.h
    "${MINE_APPLE_LIBC_SOURCE}/gen/FreeBSD/readpassphrase.c" sdk/include/readpassphrase.h
    "${MINE_APPLE_LIBC_SOURCE}/stdlib/FreeBSD/getopt.c"
    "${MINE_APPLE_LIBC_SOURCE}/stdlib/FreeBSD/getopt_long.c"
    src/runtime/bsd/libc_private.h tools/build_guest.py tools/guest_versions.py tools/build_frameworks.py tools/build_graphemes.py
    ${GRAPHEME_INPUTS} third_party/recipes/unicode-graphemes.json third_party/sources.lock.json
    tools/build_suffixes.py third_party/public-suffix/public_suffix_list.dat third_party/recipes/public-suffix-list.json
    "${MINE_OBJC_TRAMPOLINES_SOURCE}/runtime/objc-blocktramps-x86_64.s"
    src/blocks/trampoline_tail.S
    src/blocks/nsblock.mm src/blocks/atexit_blocks.c
    src/support/crash_annotations.c
    src/runtime/math/darwin_fenv.c
    src/runtime/math/darwin_exp10.c src/runtime/math/darwin_vector.c src/runtime/math/darwin_long_double.c
    src/runtime/bsd/bsd_compat.h src/runtime/bsd/namespace.h src/runtime/bsd/un-namespace.h
    "${MINE_APPLE_LIBC_SOURCE}/gen/FreeBSD/fmtcheck.c" "${MINE_APPLE_LIBC_SOURCE}/stdlib/FreeBSD/random.c"
    "${MINE_APPLE_LIBC_SOURCE}/stdlib/FreeBSD/strhash.c" "${MINE_APPLE_LIBC_SOURCE}/include/strhash.h"
    "${MINE_APPLE_LIBC_SOURCE}/net/FreeBSD/inet_net_ntop.c" "${MINE_APPLE_LIBC_SOURCE}/net/FreeBSD/inet_net_pton.c"
    "${MINE_APPLE_LIBC_SOURCE}/fbsdcompat/port_before.h" "${MINE_APPLE_LIBC_SOURCE}/fbsdcompat/port_after.h"
    src/runtime/bsd/arpa/nameser.h
    ${MINE_SOUNDANALYSIS_INPUTS} tools/prepare_sound_classifier.py
    src/frameworks/SoundAnalysis/backend/worker.py src/frameworks/SoundAnalysis/backend/resample.cpp
    third_party/recipes/soundanalysis-yamnet.json
    tools/prepare_vision_detector.py third_party/recipes/vision-efficientdet.json
    src/frameworks/Vision/backend/animal_detector.py ${MINE_VISION_DETECTOR_INPUT}
    tools/prepare_dispatch.py tools/fetch_sources.py third_party/recipes/libdispatch.json
    third_party/patches/libdispatch-mine-platform.patch third_party/patches/libdispatch-mine-events.patch third_party/patches/libdispatch-mine-mach-send.patch third_party/patches/libdispatch-mine-resources.patch third_party/patches/libdispatch-mine-serial-executor.patch
    tools/prepare_objc.py third_party/recipes/objc4.json third_party/recipes/dyld-objc-header.json
    third_party/recipes/openlibm.json third_party/recipes/bzip2.json ${BZIP2_INPUTS} third_party/recipes/zlib.json ${ZLIB_INPUTS} third_party/recipes/lzfse.json ${LZFSE_INPUTS}
    src/runtime/compression/compression.c
    third_party/recipes/expat.json third_party/licenses/Expat.txt "${MINE_EXPAT_SOURCE}/COPYING" ${EXPAT_INPUTS}
    tools/prepare_libxml2.py third_party/recipes/libxml2-guest.json third_party/licenses/libxml2.txt
    "${MINE_LIBXML2_SOURCE}/Copyright" ${LIBXML2_HEADERS} ${LIBXML2_SOURCES}
    "${MINE_ICU_DATA}" "${MINE_ICU_DATA_RECORD}"
    third_party/recipes/sqlite.json ${SQLITE_INPUTS}
    tools/build_security.py third_party/recipes/mbedtls-security.json ${SECURITY_MBEDTLS_INPUTS}
    tools/build_curl.py tools/build_cups.py src/runtime/cups/tls.c third_party/recipes/cups.json third_party/recipes/quirc.json third_party/patches/cups-no-dnssd-queues.patch third_party/recipes/curl.json third_party/recipes/mbedtls.json
    third_party/recipes/curl-guest.json third_party/patches/curl-mine-guest-posix.patch
    "${MINE_CURL_SOURCE}/COPYING" "${MINE_MBEDTLS_SOURCE}/LICENSE" ${CURL_GUEST_INPUTS}
    tools/build_lcms.py third_party/recipes/lcms2-guest.json third_party/licenses/Little-CMS.txt
    "${MINE_LCMS_SOURCE}/LICENSE" src/frameworks/ColorSync/exports.list ${LCMS_GUEST_INPUTS}
    third_party/patches/objc4-mine-platform.patch
    third_party/recipes/libunwind.json third_party/recipes/libcxx-headers.json
    third_party/recipes/libcxxabi.json third_party/recipes/compiler-rt-integer.json
    third_party/recipes/compiler-rt-c-personality.json
    third_party/recipes/libcxx.json third_party/recipes/libc-common-utilities.json
    third_party/recipes/apple-libc-errors.json third_party/recipes/blocks.json third_party/recipes/objc-trampolines.json
    "${MINE_GUEST_CLANG}" "${MINE_GUEST_LD}" "${MINE_GUEST_AR}" VERBATIM)
include(cmake/guest_lzma.cmake)
mine_guest_lzma(x86_64 "${CMAKE_BINARY_DIR}/runtime" "${MINE_GUEST_CLANG}" "${CMAKE_BINARY_DIR}/guest.stamp")
add_custom_target(mine_guest ALL DEPENDS "${CMAKE_BINARY_DIR}/guest.stamp" "${MINE_GUEST_LZMA}")
add_dependencies(mine_guest mine-apfs-fuse)
add_dependencies(mine_guest mine_video_codec mine-exec-normalize)
include(cmake/swift_runtime.cmake)
include(CTest)
if(BUILD_TESTING)
  function(mine_add_dnssd_nat_test arch)
    add_test(NAME dnssd_nat_${arch} COMMAND "${Python3_EXECUTABLE}"
      "${CMAKE_SOURCE_DIR}/tests/integration/dnssd_nat.py" --mine "$<TARGET_FILE:mine>"
      --build "${CMAKE_BINARY_DIR}" --linker "${MINE_GUEST_LD}" --arch ${arch})
    set_tests_properties(dnssd_nat_${arch} PROPERTIES RESOURCE_LOCK mine_natpmp_port TIMEOUT 25)
  endfunction()
  mine_add_dnssd_nat_test(x86_64)
  if(TARGET mine_arm64_runtime)
    mine_add_dnssd_nat_test(arm64)
  endif()
  if(TARGET mine_swift_coretransferable AND TARGET mine_swift_arm64_coretransferable)
    find_program(MINE_SWIFT_PROBE_OBJCOPY NAMES llvm-objcopy)
    if(MINE_SWIFT_PROBE_OBJCOPY)
      add_test(NAME swift_coretransferable COMMAND "${Python3_EXECUTABLE}"
        "${CMAKE_SOURCE_DIR}/tests/integration/swift_coretransferable.py"
        --mine "$<TARGET_FILE:mine>" --build "${CMAKE_BINARY_DIR}"
        --linker "${MINE_GUEST_LD}" --objcopy "${MINE_SWIFT_PROBE_OBJCOPY}")
      set_tests_properties(swift_coretransferable PROPERTIES TIMEOUT 75)
    endif()
  endif()
  if(TARGET mine_swift_observation AND TARGET mine_swift_stringprocessing
      AND TARGET mine_swift_arm64_observation AND TARGET mine_swift_arm64_stringprocessing
      AND TARGET mine_swift_foundation AND TARGET mine_swift_arm64_foundation)
    add_test(NAME swift_language_overlays COMMAND "${Python3_EXECUTABLE}"
      "${CMAKE_SOURCE_DIR}/tests/integration/swift_language_overlays.py"
      --mine "$<TARGET_FILE:mine>" --build "${CMAKE_BINARY_DIR}" --linker "${MINE_GUEST_LD}")
    set_tests_properties(swift_language_overlays PROPERTIES TIMEOUT 75)
  endif()
  if(TARGET mine_swiftui AND TARGET mine_swift_arm64_swiftui)
    add_test(NAME swift_labeled_content COMMAND "${Python3_EXECUTABLE}"
      "${CMAKE_SOURCE_DIR}/tests/integration/swift_labeled_content.py"
      --mine "$<TARGET_FILE:mine>" --build "${CMAKE_BINARY_DIR}" --linker "${MINE_GUEST_LD}")
    set_tests_properties(swift_labeled_content PROPERTIES TIMEOUT 75)
  endif()
  if(TARGET mine_swift_avfoundation AND TARGET mine_swift_applearchive
      AND TARGET mine_swift_os AND TARGET mine_swift_oslog
      AND TARGET mine_swift_arm64_avfoundation AND TARGET mine_swift_arm64_applearchive
      AND TARGET mine_swift_arm64_os AND TARGET mine_swift_arm64_oslog)
    add_test(NAME swift_media_overlays COMMAND "${Python3_EXECUTABLE}"
      "${CMAKE_SOURCE_DIR}/tests/integration/swift_media_overlays.py"
      --mine "$<TARGET_FILE:mine>" --build "${CMAKE_BINARY_DIR}" --linker "${MINE_GUEST_LD}"
      --clang-x86 "${MINE_GUEST_CLANG}" --clang-arm "${MINE_ARM64_CLANG}")
    set_tests_properties(swift_media_overlays PROPERTIES TIMEOUT 75 SKIP_RETURN_CODE 77)
  endif()
  add_executable(mine-guest-ranges-test tests/loader/guest_ranges.cpp)
  target_link_libraries(mine-guest-ranges-test PRIVATE mine_core)
  set_target_properties(mine-guest-ranges-test PROPERTIES RUNTIME_OUTPUT_DIRECTORY "${CMAKE_BINARY_DIR}/bin")
  add_test(NAME guest_ranges COMMAND mine-guest-ranges-test)

  add_executable(mine-ohos-task-transport-test tests/loader/ohos_task_transport.cpp
    harmony/entry/src/main/cpp/session_bus.cpp)
  target_compile_features(mine-ohos-task-transport-test PRIVATE cxx_std_20)
  target_include_directories(mine-ohos-task-transport-test PRIVATE harmony/entry/src/main/cpp)
  add_test(NAME ohos_task_transport COMMAND mine-ohos-task-transport-test)
  set_tests_properties(guest_ranges PROPERTIES TIMEOUT 30)
  add_executable(mine-arm64-narrow-test tests/loader/arm64_narrow.cpp)
  target_link_libraries(mine-arm64-narrow-test PRIVATE mine_core)
  set_target_properties(mine-arm64-narrow-test PROPERTIES RUNTIME_OUTPUT_DIRECTORY "${CMAKE_BINARY_DIR}/bin")
  add_test(NAME arm64_narrow COMMAND mine-arm64-narrow-test)
  set_tests_properties(arm64_narrow PROPERTIES TIMEOUT 15)
  add_executable(mine-arm64-edges-test tests/loader/arm64_edges.cpp)
  target_link_libraries(mine-arm64-edges-test PRIVATE mine_core)
  set_target_properties(mine-arm64-edges-test PROPERTIES RUNTIME_OUTPUT_DIRECTORY "${CMAKE_BINARY_DIR}/bin")
  add_test(NAME arm64_edges COMMAND mine-arm64-edges-test)
  set_tests_properties(arm64_edges PROPERTIES TIMEOUT 15)
  if(MINE_ARM64_RUNTIME)
    add_test(NAME arm64_vm_span COMMAND "${Python3_EXECUTABLE}" -B
      "${CMAKE_SOURCE_DIR}/tests/loader/check_arm64_vm_span.py"
      "$<TARGET_FILE:mine>" "${CMAKE_BINARY_DIR}" "${MINE_ARM64_CLANG}" "${MINE_GUEST_LD}")
    set_tests_properties(arm64_vm_span PROPERTIES TIMEOUT 45)
    add_test(NAME arm64_terminal_controls COMMAND "${Python3_EXECUTABLE}" -B
      "${CMAKE_SOURCE_DIR}/tests/loader/check_terminal_controls.py"
      "$<TARGET_FILE:mine>" "${CMAKE_BINARY_DIR}" "${MINE_ARM64_CLANG}" "${MINE_GUEST_LD}")
    set_tests_properties(arm64_terminal_controls PROPERTIES TIMEOUT 30 SKIP_RETURN_CODE 77)
    add_test(NAME arm64e_pointer_auth COMMAND "${Python3_EXECUTABLE}" -B
      "${CMAKE_SOURCE_DIR}/tests/loader/check_arm64e_pointer_auth.py"
      "$<TARGET_FILE:mine>" "${CMAKE_BINARY_DIR}/runtime" "${MINE_ARM64_CLANG}" "${MINE_GUEST_LD}")
    set_tests_properties(arm64e_pointer_auth PROPERTIES TIMEOUT 45)
    add_test(NAME arm64e_callback_abi COMMAND "${Python3_EXECUTABLE}" -B
      "${CMAKE_SOURCE_DIR}/tests/loader/check_arm64e_callback_abi.py"
      "$<TARGET_FILE:mine>" "${CMAKE_BINARY_DIR}/runtime" "${MINE_ARM64_CLANG}" "${MINE_GUEST_LD}")
    set_tests_properties(arm64e_callback_abi PROPERTIES TIMEOUT 60)
    add_test(NAME signal_context COMMAND "${Python3_EXECUTABLE}" -B
      "${CMAKE_SOURCE_DIR}/tests/loader/check_signal_context.py"
      "$<TARGET_FILE:mine>" "${CMAKE_BINARY_DIR}/runtime" "${MINE_GUEST_CLANG}"
      "${MINE_ARM64_CLANG}" "${MINE_GUEST_LD}")
    set_tests_properties(signal_context PROPERTIES TIMEOUT 45)
  endif()
  add_executable(mine-native-bridge-boundary-test tests/loader/native_bridge_boundary.c
    src/launcher/native_arena.c src/launcher/native_wait.S src/launcher/native_bridge_syscall.S)
  target_include_directories(mine-native-bridge-boundary-test PRIVATE src/launcher)
  target_link_libraries(mine-native-bridge-boundary-test PRIVATE Threads::Threads)
  set_target_properties(mine-native-bridge-boundary-test PROPERTIES RUNTIME_OUTPUT_DIRECTORY "${CMAKE_BINARY_DIR}/bin")
  add_test(NAME native_bridge_boundary COMMAND "${CMAKE_COMMAND}" -E env
    --unset=MINE_NATIVE_BRIDGE_FAST "$<TARGET_FILE:mine-native-bridge-boundary-test>")
  set_tests_properties(native_bridge_boundary PROPERTIES TIMEOUT 15)
  add_executable(mine-iokit-catalog-test tests/loader/iokit_catalog.cpp)
  target_link_libraries(mine-iokit-catalog-test PRIVATE mine_core)
  set_target_properties(mine-iokit-catalog-test PROPERTIES RUNTIME_OUTPUT_DIRECTORY "${CMAKE_BINARY_DIR}/bin")
  add_test(NAME iokit_catalog COMMAND mine-iokit-catalog-test)
  add_executable(mine-linear-layout-test tests/loader/linear_layout.cpp)
  set_target_properties(mine-linear-layout-test PROPERTIES RUNTIME_OUTPUT_DIRECTORY "${CMAKE_BINARY_DIR}/bin")
  add_test(NAME linear_layout COMMAND mine-linear-layout-test)
  add_executable(mine-ui-gpu-test tests/loader/ui_gpu.cpp src/platform/ui_gpu.cpp)
  target_link_libraries(mine-ui-gpu-test PRIVATE PkgConfig::MINE_EGL Threads::Threads)
  set_target_properties(mine-ui-gpu-test PROPERTIES RUNTIME_OUTPUT_DIRECTORY "${CMAKE_BINARY_DIR}/bin")
  add_test(NAME ui_gpu_native COMMAND mine-ui-gpu-test)
  set_tests_properties(ui_gpu_native PROPERTIES TIMEOUT 30 SKIP_RETURN_CODE 77)
  pkg_check_modules(MINE_TEST_GLES QUIET IMPORTED_TARGET glesv2)
  if(MINE_TEST_GLES_FOUND)
    add_executable(mine-ui-gpu-gles-test tests/loader/ui_gpu.cpp src/platform/ui_gpu.cpp)
    target_compile_definitions(mine-ui-gpu-gles-test PRIVATE MINE_UI_GLES)
    target_link_libraries(mine-ui-gpu-gles-test PRIVATE PkgConfig::MINE_EGL PkgConfig::MINE_TEST_GLES Threads::Threads)
    set_target_properties(mine-ui-gpu-gles-test PROPERTIES RUNTIME_OUTPUT_DIRECTORY "${CMAKE_BINARY_DIR}/bin")
    add_test(NAME ui_gpu_gles COMMAND mine-ui-gpu-gles-test)
    set_tests_properties(ui_gpu_gles PROPERTIES TIMEOUT 30 SKIP_RETURN_CODE 77)
  endif()
  add_executable(mine-ui-gpu-bridge-test tests/loader/ui_gpu_bridge.cpp)
  target_link_libraries(mine-ui-gpu-bridge-test PRIVATE mine_core PkgConfig::MINE_EGL)
  set_target_properties(mine-ui-gpu-bridge-test PROPERTIES RUNTIME_OUTPUT_DIRECTORY "${CMAKE_BINARY_DIR}/bin")
  add_test(NAME ui_gpu_bridge COMMAND mine-ui-gpu-bridge-test)
  set_tests_properties(ui_gpu_bridge PROPERTIES TIMEOUT 30 SKIP_RETURN_CODE 77)
  add_executable(mine-ui-gpu-batch-test tests/loader/ui_gpu_batch.cpp)
  target_link_libraries(mine-ui-gpu-batch-test PRIVATE mine_core PkgConfig::MINE_EGL)
  set_target_properties(mine-ui-gpu-batch-test PROPERTIES RUNTIME_OUTPUT_DIRECTORY "${CMAKE_BINARY_DIR}/bin")
  add_test(NAME ui_gpu_batch COMMAND mine-ui-gpu-batch-test)
  set_tests_properties(ui_gpu_batch PROPERTIES TIMEOUT 30 SKIP_RETURN_CODE 77)
  # Run this real-compositor probe with tests/integration/wayland_surface_transaction.py.
  # It deliberately stays outside headless CTest: its pixel oracle starts owned KWin.
  pkg_check_modules(MINE_TEST_GL REQUIRED IMPORTED_TARGET gl)
  add_executable(mine-wayland-surface-transaction tests/integration/wayland_surface_transaction.cpp)
  target_link_libraries(mine-wayland-surface-transaction PRIVATE mine_core PkgConfig::MINE_EGL PkgConfig::MINE_TEST_GL)
  set_target_properties(mine-wayland-surface-transaction PROPERTIES RUNTIME_OUTPUT_DIRECTORY "${CMAKE_BINARY_DIR}/bin")
  foreach(probe gpu_canvas gpu_images gpu_gradients gpu_rect_clips)
    add_test(NAME ui_${probe}_guest COMMAND "${CMAKE_COMMAND}" -E env
      "MINE_RUNTIME=${CMAKE_BINARY_DIR}/runtime" "$<TARGET_FILE:mine>" run
      "${CMAKE_BINARY_DIR}/probes/${probe}")
    set_tests_properties(ui_${probe}_guest PROPERTIES TIMEOUT 30 SKIP_RETURN_CODE 77)
  endforeach()
  add_test(NAME ui_disclosure_buttons_guest COMMAND "${CMAKE_COMMAND}" -E env
    "MINE_RUNTIME=${CMAKE_BINARY_DIR}/runtime" "$<TARGET_FILE:mine>" run
    "${CMAKE_BINARY_DIR}/probes/disclosure_buttons" gpu)
  set_tests_properties(ui_disclosure_buttons_guest PROPERTIES TIMEOUT 30 SKIP_RETURN_CODE 77)
  add_test(NAME ui_hud_window_guest COMMAND "${CMAKE_COMMAND}" -E env
    "MINE_RUNTIME=${CMAKE_BINARY_DIR}/runtime" "$<TARGET_FILE:mine>" run
    "${CMAKE_BINARY_DIR}/probes/hud_window" gpu)
  set_tests_properties(ui_hud_window_guest PROPERTIES TIMEOUT 30 SKIP_RETURN_CODE 77)
  pkg_check_modules(MINE_TEST_DISPLAY REQUIRED IMPORTED_TARGET wayland-server xkbcommon)
  set(MINE_XDG_SERVER "${CMAKE_CURRENT_BINARY_DIR}/mine-xdg-shell-server.h")
  add_custom_command(OUTPUT "${MINE_XDG_SERVER}"
      COMMAND "${MINE_WAYLAND_SCANNER}" server-header "${MINE_XDG_XML}" "${MINE_XDG_SERVER}"
      DEPENDS "${MINE_XDG_XML}" VERBATIM)
  add_executable(mine-wayland-fixture tests/loader/wayland_server.c "${MINE_XDG_SERVER}" "${MINE_XDG_CODE}")
  target_include_directories(mine-wayland-fixture PRIVATE "${CMAKE_CURRENT_BINARY_DIR}")
  target_link_libraries(mine-wayland-fixture PRIVATE PkgConfig::MINE_TEST_DISPLAY)
  set_target_properties(mine-wayland-fixture PROPERTIES RUNTIME_OUTPUT_DIRECTORY "${CMAKE_BINARY_DIR}/bin")
  add_executable(mine-opengl-fixture tests/loader/opengl_wayland_server.c "${MINE_XDG_SERVER}" "${MINE_XDG_CODE}")
  target_include_directories(mine-opengl-fixture PRIVATE "${CMAKE_CURRENT_BINARY_DIR}")
  target_link_libraries(mine-opengl-fixture PRIVATE PkgConfig::MINE_TEST_DISPLAY)
  set_target_properties(mine-opengl-fixture PROPERTIES RUNTIME_OUTPUT_DIRECTORY "${CMAKE_BINARY_DIR}/bin")
  add_executable(mine-dialog-fixture tests/loader/wayland_dialogs.c "${MINE_XDG_SERVER}" "${MINE_XDG_CODE}")
  target_include_directories(mine-dialog-fixture PRIVATE "${CMAKE_CURRENT_BINARY_DIR}")
  target_link_libraries(mine-dialog-fixture PRIVATE PkgConfig::MINE_TEST_DISPLAY)
  set_target_properties(mine-dialog-fixture PROPERTIES RUNTIME_OUTPUT_DIRECTORY "${CMAKE_BINARY_DIR}/bin")
  add_executable(mine-activation-fixture tests/loader/wayland_activation.c "${MINE_XDG_SERVER}" "${MINE_XDG_CODE}")
  target_include_directories(mine-activation-fixture PRIVATE "${CMAKE_CURRENT_BINARY_DIR}")
  target_link_libraries(mine-activation-fixture PRIVATE PkgConfig::MINE_TEST_DISPLAY)
  set_target_properties(mine-activation-fixture PROPERTIES RUNTIME_OUTPUT_DIRECTORY "${CMAKE_BINARY_DIR}/bin")
  add_executable(mine-closed-key-fixture tests/loader/wayland_closed_keys.c "${MINE_XDG_SERVER}" "${MINE_XDG_CODE}")
  target_include_directories(mine-closed-key-fixture PRIVATE "${CMAKE_CURRENT_BINARY_DIR}")
  target_link_libraries(mine-closed-key-fixture PRIVATE PkgConfig::MINE_TEST_DISPLAY)
  set_target_properties(mine-closed-key-fixture PROPERTIES RUNTIME_OUTPUT_DIRECTORY "${CMAKE_BINARY_DIR}/bin")
  add_executable(mine-configure-fixture tests/loader/wayland_configure.c "${MINE_XDG_SERVER}" "${MINE_XDG_CODE}")
  target_include_directories(mine-configure-fixture PRIVATE "${CMAKE_CURRENT_BINARY_DIR}")
  target_link_libraries(mine-configure-fixture PRIVATE PkgConfig::MINE_TEST_DISPLAY)
  set_target_properties(mine-configure-fixture PROPERTIES RUNTIME_OUTPUT_DIRECTORY "${CMAKE_BINARY_DIR}/bin")
  add_executable(mine-configure-test tests/loader/wayland_configure.cpp)
  target_include_directories(mine-configure-test PRIVATE src)
  target_link_libraries(mine-configure-test PRIVATE mine_core)
  set_target_properties(mine-configure-test PROPERTIES RUNTIME_OUTPUT_DIRECTORY "${CMAKE_BINARY_DIR}/bin")
  add_test(NAME wayland_configure COMMAND "${Python3_EXECUTABLE}"
    "${CMAKE_SOURCE_DIR}/tests/loader/check_wayland_configure.py"
    --peer "$<TARGET_FILE:mine-configure-fixture>" --binary "$<TARGET_FILE:mine-configure-test>")
  set_tests_properties(wayland_configure PROPERTIES TIMEOUT 30)
  set(MINE_TEST_PRESENTATION_XML "${MINE_PROTOCOLS}/stable/presentation-time/presentation-time.xml")
  if(EXISTS "${MINE_TEST_PRESENTATION_XML}")
    file(STRINGS "${MINE_TEST_PRESENTATION_XML}" MINE_TEST_PRESENTATION_V3 REGEX "name=\"variable_rate\"")
    if(MINE_TEST_PRESENTATION_V3)
      set(MINE_PRESENTATION_SERVER "${CMAKE_CURRENT_BINARY_DIR}/mine-presentation-time-server.h")
      add_custom_command(OUTPUT "${MINE_PRESENTATION_SERVER}"
        COMMAND "${MINE_WAYLAND_SCANNER}" server-header "${MINE_TEST_PRESENTATION_XML}" "${MINE_PRESENTATION_SERVER}"
        DEPENDS "${MINE_TEST_PRESENTATION_XML}" VERBATIM)
      target_sources(mine-configure-fixture PRIVATE "${MINE_PRESENTATION_SERVER}"
        "${CMAKE_CURRENT_BINARY_DIR}/mine-presentation-time.c")
      target_compile_definitions(mine-configure-fixture PRIVATE MINE_TEST_PRESENTATION_TIME)
      add_test(NAME wayland_presentation COMMAND "${Python3_EXECUTABLE}"
        "${CMAKE_SOURCE_DIR}/tests/loader/check_wayland_presentation.py"
        "$<TARGET_FILE:mine-configure-fixture>" "$<TARGET_FILE:mine>"
        "${CMAKE_BINARY_DIR}/runtime" "${CMAKE_BINARY_DIR}/probes/display_link")
      set_tests_properties(wayland_presentation PROPERTIES TIMEOUT 30)
    endif()
  endif()
  add_test(NAME loader_abi COMMAND "${Python3_EXECUTABLE}" "${CMAKE_SOURCE_DIR}/tests/loader/test_loader.py"
    --mine "$<TARGET_FILE:mine>" --build "${CMAKE_BINARY_DIR}")
  # Each guest probe has an independent timeout. Allow startup variance across the full suite.
  set_tests_properties(loader_abi PROPERTIES TIMEOUT 120)
  add_test(NAME metal_command_lifecycle COMMAND "$<TARGET_FILE:mine>" run
    --runtime "${CMAKE_BINARY_DIR}/runtime" "${CMAKE_BINARY_DIR}/probes/metal_command_lifecycle")
  set_tests_properties(metal_command_lifecycle PROPERTIES TIMEOUT 60 SKIP_RETURN_CODE 2)
  add_test(NAME metal_fx_spatial COMMAND "$<TARGET_FILE:mine>" run
    --runtime "${CMAKE_BINARY_DIR}/runtime" "${CMAKE_BINARY_DIR}/probes/metal_fx_spatial")
  set_tests_properties(metal_fx_spatial PROPERTIES TIMEOUT 60 SKIP_RETURN_CODE 77)
  if(TARGET mine_arm64_runtime)
    add_test(NAME metal_fx_temporal COMMAND "${Python3_EXECUTABLE}" -B
      "${CMAKE_SOURCE_DIR}/tests/loader/check_metalfx_temporal.py"
      "$<TARGET_FILE:mine>" "${CMAKE_BINARY_DIR}/runtime" "${MINE_GUEST_CLANG}"
      "${MINE_ARM64_CLANG}" "${MINE_GUEST_LD}")
    set_tests_properties(metal_fx_temporal PROPERTIES TIMEOUT 60 SKIP_RETURN_CODE 77)
  endif()
  add_test(NAME metal_binary_archive COMMAND "${Python3_EXECUTABLE}"
    "${CMAKE_SOURCE_DIR}/tests/loader/check_metal_binary_archive.py"
    "$<TARGET_FILE:mine>" "${CMAKE_BINARY_DIR}/runtime" "${CMAKE_BINARY_DIR}/probes/metal_binary_archive")
  set_tests_properties(metal_binary_archive PROPERTIES TIMEOUT 70 SKIP_RETURN_CODE 77)
  add_test(NAME metal_shared_event COMMAND "${Python3_EXECUTABLE}"
    "${CMAKE_SOURCE_DIR}/tests/loader/check_metal_shared_event.py"
    "$<TARGET_FILE:mine>" "${CMAKE_BINARY_DIR}/runtime" "${CMAKE_BINARY_DIR}/probes/metal_shared_event")
  set_tests_properties(metal_shared_event PROPERTIES TIMEOUT 75 SKIP_RETURN_CODE 77)
  add_test(NAME metal_resource_heap COMMAND "$<TARGET_FILE:mine>" run
    --runtime "${CMAKE_BINARY_DIR}/runtime" "${CMAKE_BINARY_DIR}/probes/metal_resource_heap")
  set_tests_properties(metal_resource_heap PROPERTIES TIMEOUT 45 SKIP_RETURN_CODE 77)
  add_test(NAME metal_pass_fence COMMAND "$<TARGET_FILE:mine>" run
    --runtime "${CMAKE_BINARY_DIR}/runtime" "${CMAKE_BINARY_DIR}/probes/metal_pass_fence")
  set_tests_properties(metal_pass_fence PROPERTIES TIMEOUT 45 SKIP_RETURN_CODE 77)
  add_test(NAME metal_inline_bytes COMMAND "${Python3_EXECUTABLE}" -B
    "${CMAKE_SOURCE_DIR}/experimental/metal/tests/check_argument_dispatch.py"
    "${MINE_LLVM_AS}" "${CMAKE_SOURCE_DIR}/experimental/metal/fixtures/dynamic_group.ll"
    "$<TARGET_FILE:mine>" "${CMAKE_BINARY_DIR}/runtime" "${CMAKE_BINARY_DIR}/probes/metal_inline_bytes" shared_exchange)
  set_tests_properties(metal_inline_bytes PROPERTIES TIMEOUT 45 SKIP_RETURN_CODE 77)
  add_test(NAME metal_texture_blit COMMAND "$<TARGET_FILE:mine>" run
    --runtime "${CMAKE_BINARY_DIR}/runtime" "${CMAKE_BINARY_DIR}/probes/metal_texture_blit")
  set_tests_properties(metal_texture_blit PROPERTIES TIMEOUT 45 SKIP_RETURN_CODE 77)
  add_test(NAME metal_guest_argument_dispatch COMMAND "${Python3_EXECUTABLE}" -B
    "${CMAKE_SOURCE_DIR}/experimental/metal/tests/check_argument_dispatch.py"
    "${MINE_LLVM_AS}" "${CMAKE_SOURCE_DIR}/experimental/metal/fixtures/argument_dispatch.ll"
    "$<TARGET_FILE:mine>" "${CMAKE_BINARY_DIR}/runtime" "${CMAKE_BINARY_DIR}/probes/metal_argument_dispatch")
  set_tests_properties(metal_guest_argument_dispatch PROPERTIES TIMEOUT 60 SKIP_RETURN_CODE 77)
  add_test(NAME metal_guest_threadgroup_memory COMMAND "${Python3_EXECUTABLE}" -B
    "${CMAKE_SOURCE_DIR}/experimental/metal/tests/check_argument_dispatch.py"
    "${MINE_LLVM_AS}" "${CMAKE_SOURCE_DIR}/experimental/metal/fixtures/dynamic_group.ll"
    "$<TARGET_FILE:mine>" "${CMAKE_BINARY_DIR}/runtime" "${CMAKE_BINARY_DIR}/probes/metal_threadgroup_memory" shared_exchange)
  set_tests_properties(metal_guest_threadgroup_memory PROPERTIES TIMEOUT 15 SKIP_RETURN_CODE 77)
  add_test(NAME metal_guest_barrier_regions COMMAND "${Python3_EXECUTABLE}" -B
    "${CMAKE_SOURCE_DIR}/experimental/metal/tests/check_argument_dispatch.py"
    "${MINE_LLVM_AS}" "${CMAKE_SOURCE_DIR}/experimental/metal/fixtures/barrier_regions.ll"
    "$<TARGET_FILE:mine>" "${CMAKE_BINARY_DIR}/runtime" "${CMAKE_BINARY_DIR}/probes/metal_barrier_regions"
    barrier_regions prepare_indirect_groups)
  set_tests_properties(metal_guest_barrier_regions PROPERTIES TIMEOUT 15 SKIP_RETURN_CODE 77)
  add_test(NAME scdynamic_store_snapshot COMMAND "${Python3_EXECUTABLE}"
    "${CMAKE_SOURCE_DIR}/tests/integration/scdynamic_store_snapshot.py"
    --mine "$<TARGET_FILE:mine>" --runtime "${CMAKE_BINARY_DIR}/runtime"
    --probe "${CMAKE_BINARY_DIR}/probes/scdynamic_store_snapshot")
  set_tests_properties(scdynamic_store_snapshot PROPERTIES TIMEOUT 60 SKIP_RETURN_CODE 77)
  add_test(NAME dns_configuration COMMAND "${Python3_EXECUTABLE}"
    "${CMAKE_SOURCE_DIR}/tests/integration/dns_configuration.py"
    --mine "$<TARGET_FILE:mine>" --runtime "${CMAKE_BINARY_DIR}/runtime"
    --probe "${CMAKE_BINARY_DIR}/probes/dns_configuration")
  set_tests_properties(dns_configuration PROPERTIES TIMEOUT 30)
  add_library(mine-commpage-collision MODULE tests/integration/commpage_collision.c)
  add_test(NAME guest_target_profile COMMAND "${Python3_EXECUTABLE}"
    "${CMAKE_SOURCE_DIR}/tests/integration/guest_target_profile.py"
    --mine "$<TARGET_FILE:mine>" --build "${CMAKE_BINARY_DIR}"
    --collision-library "$<TARGET_FILE:mine-commpage-collision>")
  set_tests_properties(guest_target_profile PROPERTIES TIMEOUT 90)
  add_test(NAME nsconnection COMMAND "${Python3_EXECUTABLE}"
    "${CMAKE_SOURCE_DIR}/tests/integration/nsconnection.py"
    --mine "$<TARGET_FILE:mine>" --runtime "${CMAKE_BINARY_DIR}/runtime"
    --probe "${CMAKE_BINARY_DIR}/probes/nsconnection")
  set_tests_properties(nsconnection PROPERTIES TIMEOUT 40)
  add_test(NAME file_coordination COMMAND "${Python3_EXECUTABLE}"
    "${CMAKE_SOURCE_DIR}/tests/integration/file_coordination.py"
    --mine "$<TARGET_FILE:mine>" --runtime "${CMAKE_BINARY_DIR}/runtime"
    --probe "${CMAKE_BINARY_DIR}/probes/file_coordination")
  set_tests_properties(file_coordination PROPERTIES TIMEOUT 60)
  if(MINE_ARM64_RUNTIME)
    add_test(NAME file_version_presenters COMMAND "${Python3_EXECUTABLE}"
      "${CMAKE_SOURCE_DIR}/tests/loader/check_file_version_presenters.py"
      "$<TARGET_FILE:mine>" "${CMAKE_BINARY_DIR}/runtime" "${MINE_GUEST_CLANG}"
      "${MINE_ARM64_CLANG}" "${MINE_GUEST_LD}")
    set_tests_properties(file_version_presenters PROPERTIES TIMEOUT 75)
  endif()
  add_test(NAME upload_snapshot COMMAND "${Python3_EXECUTABLE}" -B
    "${CMAKE_SOURCE_DIR}/tests/integration/upload_snapshot.py"
    --mine "$<TARGET_FILE:mine>" --runtime "${CMAKE_BINARY_DIR}/runtime"
    --probe "${CMAKE_BINARY_DIR}/probes/file_coordination")
  set_tests_properties(upload_snapshot PROPERTIES TIMEOUT 60)
  add_test(NAME mdquery_live COMMAND "$<TARGET_FILE:mine>" run
    --runtime "${CMAKE_BINARY_DIR}/runtime" "${CMAKE_BINARY_DIR}/probes/mdquery_live")
  set_tests_properties(mdquery_live PROPERTIES TIMEOUT 30)
  add_test(NAME mdquery_catalog COMMAND "${Python3_EXECUTABLE}" -B
    "${CMAKE_SOURCE_DIR}/tests/integration/mdquery_catalog.py"
    --mine "$<TARGET_FILE:mine>" --runtime "${CMAKE_BINARY_DIR}/runtime"
    --probe "${CMAKE_BINARY_DIR}/probes/mdquery_catalog"
    --pdf-probe "${CMAKE_BINARY_DIR}/probes/pdfkit_text")
  set_tests_properties(mdquery_catalog PROPERTIES TIMEOUT 60)
  add_test(NAME cfhost COMMAND "$<TARGET_FILE:mine>" run
    --runtime "${CMAKE_BINARY_DIR}/runtime" "${CMAKE_BINARY_DIR}/probes/cfhost")
  set_tests_properties(cfhost PROPERTIES TIMEOUT 30)
  add_test(NAME runloop_block_phases COMMAND "${Python3_EXECUTABLE}"
    "${CMAKE_SOURCE_DIR}/tests/integration/runloop_block_phases.py"
    --mine "$<TARGET_FILE:mine>" --runtime "${CMAKE_BINARY_DIR}/runtime"
    --clang "${MINE_GUEST_CLANG}" --ld "${MINE_GUEST_LD}"
    --resource-dir "${MINE_GUEST_RESOURCE_DIR}"
    --objc-headers "${CMAKE_BINARY_DIR}/objc-headers")
  set_tests_properties(runloop_block_phases PROPERTIES TIMEOUT 60)
  if(MINE_ARM64_RUNTIME)
    add_test(NAME arm64_native_atomics COMMAND "${Python3_EXECUTABLE}"
      "${CMAKE_SOURCE_DIR}/tests/integration/arm64_native_atomics.py"
      --mine "$<TARGET_FILE:mine>" --runtime "${CMAKE_BINARY_DIR}/runtime"
      --clang "${MINE_ARM64_CLANG}" --ld "${MINE_GUEST_LD}")
    set_tests_properties(arm64_native_atomics PROPERTIES TIMEOUT 90)
  endif()
  add_test(NAME nssound_objects COMMAND "${Python3_EXECUTABLE}"
    "${CMAKE_SOURCE_DIR}/tests/integration/nssound_objects.py"
    --mine "$<TARGET_FILE:mine>" --build "${CMAKE_BINARY_DIR}")
  set_tests_properties(nssound_objects PROPERTIES TIMEOUT 60)
  add_test(NAME nssound_layout COMMAND "${Python3_EXECUTABLE}"
    "${CMAKE_SOURCE_DIR}/tests/integration/nssound_layout.py"
    --mine "$<TARGET_FILE:mine>" --build "${CMAKE_BINARY_DIR}")
  set_tests_properties(nssound_layout PROPERTIES TIMEOUT 60)
  add_test(NAME audio_unit_output COMMAND "${Python3_EXECUTABLE}"
    "${CMAKE_SOURCE_DIR}/tests/loader/check_audio_output.py"
    "$<TARGET_FILE:mine>" "${CMAKE_BINARY_DIR}/runtime"
    "${CMAKE_BINARY_DIR}/probes/audio_unit_output")
  set_tests_properties(audio_unit_output PROPERTIES TIMEOUT 30 SKIP_RETURN_CODE 77)
  add_test(NAME coreaudio_reconnect COMMAND "${Python3_EXECUTABLE}"
    "${CMAKE_SOURCE_DIR}/tests/loader/check_coreaudio_reconnect.py"
    "$<TARGET_FILE:mine>" "${CMAKE_BINARY_DIR}/runtime"
    "${CMAKE_BINARY_DIR}/probes/coreaudio_reconnect")
  set_tests_properties(coreaudio_reconnect PROPERTIES TIMEOUT 45 SKIP_RETURN_CODE 77)
  add_test(NAME audio_unit_cancel COMMAND "${Python3_EXECUTABLE}"
    "${CMAKE_SOURCE_DIR}/tests/loader/check_audio_unit_cancel.py"
    "$<TARGET_FILE:mine>" "${CMAKE_BINARY_DIR}/runtime"
    "${CMAKE_BINARY_DIR}/probes/audio_unit_cancel")
  set_tests_properties(audio_unit_cancel PROPERTIES TIMEOUT 30 SKIP_RETURN_CODE 77)
  add_test(NAME poll_cancel_limits COMMAND "${Python3_EXECUTABLE}"
    "${CMAKE_SOURCE_DIR}/tests/loader/check_poll_limit.py"
    --mine "$<TARGET_FILE:mine>" --runtime "${CMAKE_BINARY_DIR}/runtime"
    --probe "${CMAKE_BINARY_DIR}/probes/poll_limit"
    --output "${CMAKE_BINARY_DIR}/poll-limit-results.json")
  set_tests_properties(poll_cancel_limits PROPERTIES TIMEOUT 25)
  add_test(NAME videotoolbox_delayed_frames COMMAND "${Python3_EXECUTABLE}"
    "${CMAKE_SOURCE_DIR}/tests/loader/check_videotoolbox_delayed.py"
    "$<TARGET_FILE:mine>" "${CMAKE_BINARY_DIR}/runtime"
    "${CMAKE_BINARY_DIR}/probes/videotoolbox_delayed")
  set_tests_properties(videotoolbox_delayed_frames PROPERTIES TIMEOUT 45 SKIP_RETURN_CODE 77)
  add_test(NAME videotoolbox_decode_policy COMMAND "${Python3_EXECUTABLE}"
    "${CMAKE_SOURCE_DIR}/tests/loader/check_videotoolbox_policy.py"
    "$<TARGET_FILE:mine>" "${CMAKE_BINARY_DIR}/runtime"
    "${CMAKE_BINARY_DIR}/probes/videotoolbox_policy")
  set_tests_properties(videotoolbox_decode_policy PROPERTIES TIMEOUT 45 SKIP_RETURN_CODE 77)
  add_test(NAME videotoolbox_hevc_decode COMMAND "${Python3_EXECUTABLE}"
    "${CMAKE_SOURCE_DIR}/tests/loader/check_videotoolbox_hevc.py"
    "$<TARGET_FILE:mine>" "${CMAKE_BINARY_DIR}/runtime"
    "${CMAKE_BINARY_DIR}/probes/videotoolbox_hevc"
    "${CMAKE_SOURCE_DIR}/work/videotoolbox-hevc-20261126/hevc_fixture.mp4")
  set_tests_properties(videotoolbox_hevc_decode PROPERTIES TIMEOUT 120 SKIP_RETURN_CODE 77)
  add_test(NAME dlclose_unload COMMAND "${Python3_EXECUTABLE}"
    "${CMAKE_SOURCE_DIR}/tests/loader/check_dlclose_unload.py"
    "$<TARGET_FILE:mine>" "${CMAKE_BINARY_DIR}/runtime")
  set_tests_properties(dlclose_unload PROPERTIES TIMEOUT 60 SKIP_RETURN_CODE 77)
  add_test(NAME devicecheck_attestation COMMAND "${Python3_EXECUTABLE}"
    "${CMAKE_SOURCE_DIR}/tests/loader/check_devicecheck.py"
    "$<TARGET_FILE:mine>" "${CMAKE_BINARY_DIR}/runtime"
    "${CMAKE_BINARY_DIR}/probes/devicecheck_values")
  set_tests_properties(devicecheck_attestation PROPERTIES TIMEOUT 90 SKIP_RETURN_CODE 77)
  if(MINE_ARM64_RUNTIME)
    add_test(NAME asset_reader_prores COMMAND "${Python3_EXECUTABLE}"
      "${CMAKE_SOURCE_DIR}/tests/loader/check_asset_reader_prores.py"
      "$<TARGET_FILE:mine>" "${CMAKE_BINARY_DIR}/runtime" "${MINE_GUEST_CLANG}"
      "${MINE_ARM64_CLANG}" "${MINE_GUEST_LD}")
    set_tests_properties(asset_reader_prores PROPERTIES TIMEOUT 90 SKIP_RETURN_CODE 77)
    foreach(media_test IN ITEMS asset_reader_stored_samples asset_reader_fragment_recovery prores_alpha_encode asset_reader_prores_depth coremediaio_camera avcapture_camera avcapture_av_sync avcapture_movie_file avcapture_preview)
      add_test(NAME ${media_test} COMMAND "${Python3_EXECUTABLE}"
        "${CMAKE_SOURCE_DIR}/tests/loader/check_${media_test}.py"
        "$<TARGET_FILE:mine>" "${CMAKE_BINARY_DIR}/runtime" "${MINE_GUEST_CLANG}"
        "${MINE_ARM64_CLANG}" "${MINE_GUEST_LD}")
      set_tests_properties(${media_test} PROPERTIES TIMEOUT 90 SKIP_RETURN_CODE 77)
    endforeach()
    set_tests_properties(coremediaio_camera avcapture_camera avcapture_av_sync avcapture_movie_file PROPERTIES RESOURCE_LOCK mine_v4l2_loopback)
    add_test(NAME avcapture_output_synchronizer COMMAND "${Python3_EXECUTABLE}"
      "${CMAKE_SOURCE_DIR}/tests/loader/check_avcapture_output_synchronizer.py"
      "$<TARGET_FILE:mine>" "${CMAKE_BINARY_DIR}/runtime" "${MINE_GUEST_CLANG}"
      "${MINE_ARM64_CLANG}" "${MINE_GUEST_LD}")
    set_tests_properties(avcapture_output_synchronizer PROPERTIES TIMEOUT 45)
    add_test(NAME avcapture_output_synchronizer_loopback COMMAND "${Python3_EXECUTABLE}"
      "${CMAKE_SOURCE_DIR}/tests/loader/check_avcapture_av_sync.py" --synchronizer
      "$<TARGET_FILE:mine>" "${CMAKE_BINARY_DIR}/runtime" "${MINE_GUEST_CLANG}"
      "${MINE_ARM64_CLANG}" "${MINE_GUEST_LD}")
    set_tests_properties(avcapture_output_synchronizer_loopback PROPERTIES
      TIMEOUT 90 SKIP_RETURN_CODE 77 RESOURCE_LOCK mine_v4l2_loopback)
    add_test(NAME asset_writer_fragments COMMAND "${Python3_EXECUTABLE}"
      "${CMAKE_SOURCE_DIR}/tests/loader/check_asset_writer_fragments.py"
      "$<TARGET_FILE:mine>" "${CMAKE_BINARY_DIR}/runtime" "${MINE_GUEST_CLANG}"
      "${MINE_ARM64_CLANG}" "${MINE_GUEST_LD}")
    set_tests_properties(asset_writer_fragments PROPERTIES TIMEOUT 90 SKIP_RETURN_CODE 77)
    add_test(NAME avcapture_movie_fragments COMMAND "${Python3_EXECUTABLE}"
      "${CMAKE_SOURCE_DIR}/tests/loader/check_asset_writer_fragments.py" --capture
      "$<TARGET_FILE:mine>" "${CMAKE_BINARY_DIR}/runtime" "${MINE_GUEST_CLANG}"
      "${MINE_ARM64_CLANG}" "${MINE_GUEST_LD}")
    set_tests_properties(avcapture_movie_fragments PROPERTIES
      TIMEOUT 90 SKIP_RETURN_CODE 77 RESOURCE_LOCK mine_v4l2_loopback)
    foreach(prores_test IN ITEMS videotoolbox_prores_encode videotoolbox_prores_decode)
      add_test(NAME ${prores_test} COMMAND "${Python3_EXECUTABLE}"
        "${CMAKE_SOURCE_DIR}/tests/loader/check_${prores_test}.py"
        "$<TARGET_FILE:mine>" "${CMAKE_BINARY_DIR}/runtime" "${MINE_GUEST_CLANG}"
        "${MINE_ARM64_CLANG}" "${MINE_GUEST_LD}")
      set_tests_properties(${prores_test} PROPERTIES TIMEOUT 120 SKIP_RETURN_CODE 77)
    endforeach()
    add_test(NAME videotoolbox_av1_decode COMMAND "${Python3_EXECUTABLE}"
      "${CMAKE_SOURCE_DIR}/tests/loader/check_videotoolbox_av1_decode.py"
      "$<TARGET_FILE:mine>" "${CMAKE_BINARY_DIR}/runtime" "${MINE_GUEST_CLANG}"
      "${MINE_ARM64_CLANG}" "${MINE_GUEST_LD}")
    set_tests_properties(videotoolbox_av1_decode PROPERTIES TIMEOUT 120 SKIP_RETURN_CODE 77)
    add_test(NAME videotoolbox_hevc_encode COMMAND "${Python3_EXECUTABLE}"
      "${CMAKE_SOURCE_DIR}/tests/loader/check_videotoolbox_hevc_encode.py"
      "$<TARGET_FILE:mine>" "${CMAKE_BINARY_DIR}/runtime" "${MINE_GUEST_CLANG}"
      "${MINE_ARM64_CLANG}" "${MINE_GUEST_LD}")
    set_tests_properties(videotoolbox_hevc_encode PROPERTIES TIMEOUT 120 SKIP_RETURN_CODE 77)
    add_test(NAME asset_writer_packed_h264 COMMAND "${Python3_EXECUTABLE}"
      "${CMAKE_SOURCE_DIR}/tests/loader/check_asset_writer_packed_h264.py"
      "$<TARGET_FILE:mine>" "${CMAKE_BINARY_DIR}/runtime" "${MINE_GUEST_CLANG}"
      "${MINE_ARM64_CLANG}" "${MINE_GUEST_LD}")
    set_tests_properties(asset_writer_packed_h264 PROPERTIES TIMEOUT 120 SKIP_RETURN_CODE 77)
    add_test(NAME videotoolbox_main10_transcode COMMAND "${Python3_EXECUTABLE}"
      "${CMAKE_SOURCE_DIR}/tests/loader/check_videotoolbox_main10_transcode.py"
      "$<TARGET_FILE:mine>" "${CMAKE_BINARY_DIR}/runtime" "${MINE_GUEST_CLANG}"
      "${MINE_ARM64_CLANG}" "${MINE_GUEST_LD}")
    set_tests_properties(videotoolbox_main10_transcode PROPERTIES TIMEOUT 120 SKIP_RETURN_CODE 77)
    add_test(NAME security_persistence COMMAND "${Python3_EXECUTABLE}"
      "${CMAKE_SOURCE_DIR}/tests/loader/check_security_persistence.py"
      "$<TARGET_FILE:mine>" "${CMAKE_BINARY_DIR}/runtime" "${MINE_GUEST_CLANG}"
      "${MINE_ARM64_CLANG}" "${MINE_GUEST_LD}")
    set_tests_properties(security_persistence PROPERTIES TIMEOUT 120)
    add_test(NAME speech_file_unavailable COMMAND "${Python3_EXECUTABLE}"
      "${CMAKE_SOURCE_DIR}/tests/loader/check_speech_file.py" --unavailable
      "$<TARGET_FILE:mine>" "${CMAKE_BINARY_DIR}/runtime" "${MINE_GUEST_CLANG}"
      "${MINE_ARM64_CLANG}" "${MINE_GUEST_LD}")
    add_test(NAME speech_file_backend COMMAND "${Python3_EXECUTABLE}"
      "${CMAKE_SOURCE_DIR}/tests/loader/check_speech_file.py" --backend
      "$<TARGET_FILE:mine>" "${CMAKE_BINARY_DIR}/runtime" "${MINE_GUEST_CLANG}"
      "${MINE_ARM64_CLANG}" "${MINE_GUEST_LD}")
    set_tests_properties(speech_file_unavailable speech_file_backend PROPERTIES TIMEOUT 90 SKIP_RETURN_CODE 77)
    add_test(NAME mach_ool_memory COMMAND "${Python3_EXECUTABLE}"
      "${CMAKE_SOURCE_DIR}/tests/loader/check_mach_ool_memory.py"
      "$<TARGET_FILE:mine>" "${CMAKE_BINARY_DIR}/runtime" "${MINE_GUEST_CLANG}"
      "${MINE_ARM64_CLANG}" "${MINE_GUEST_LD}")
    set_tests_properties(mach_ool_memory PROPERTIES TIMEOUT 65)
    add_test(NAME sysvipc_roundtrip COMMAND "${Python3_EXECUTABLE}"
      "${CMAKE_SOURCE_DIR}/tests/loader/check_sysvipc.py"
      "$<TARGET_FILE:mine>" "${CMAKE_BINARY_DIR}/runtime" "${MINE_GUEST_CLANG}"
      "${MINE_ARM64_CLANG}" "${MINE_GUEST_LD}")
    set_tests_properties(sysvipc_roundtrip PROPERTIES TIMEOUT 40)
    add_test(NAME mach_bootstrap_rights COMMAND "${Python3_EXECUTABLE}"
      "${CMAKE_SOURCE_DIR}/tests/loader/check_mach_bootstrap_rights.py"
      "$<TARGET_FILE:mine>" "${CMAKE_BINARY_DIR}/runtime" "${MINE_GUEST_CLANG}"
      "${MINE_ARM64_CLANG}" "${MINE_GUEST_LD}")
    set_tests_properties(mach_bootstrap_rights PROPERTIES TIMEOUT 65)
    add_test(NAME nsxpc_mach_service COMMAND "${Python3_EXECUTABLE}"
      "${CMAKE_SOURCE_DIR}/tests/loader/check_nsxpc_mach_service.py"
      "$<TARGET_FILE:mine>" "${CMAKE_BINARY_DIR}/runtime" "${MINE_GUEST_CLANG}"
      "${MINE_ARM64_CLANG}" "${MINE_GUEST_LD}")
    set_tests_properties(nsxpc_mach_service PROPERTIES TIMEOUT 100)
    add_test(NAME xpc_connections COMMAND "${Python3_EXECUTABLE}"
      "${CMAKE_SOURCE_DIR}/tests/loader/check_xpc_connections.py"
      "$<TARGET_FILE:mine>" "${CMAKE_BINARY_DIR}/runtime" "${MINE_GUEST_CLANG}"
      "${MINE_ARM64_CLANG}" "${MINE_GUEST_LD}")
    set_tests_properties(xpc_connections PROPERTIES TIMEOUT 100)
    add_test(NAME nsxpc_job_activation COMMAND "${Python3_EXECUTABLE}"
      "${CMAKE_SOURCE_DIR}/tests/loader/check_launch_job_activation.py"
      "$<TARGET_FILE:mine>" "${CMAKE_BINARY_DIR}/runtime" "${MINE_GUEST_CLANG}"
      "${MINE_ARM64_CLANG}" "${MINE_GUEST_LD}")
    set_tests_properties(nsxpc_job_activation PROPERTIES TIMEOUT 100)
    add_test(NAME eventkit_transactions COMMAND "${Python3_EXECUTABLE}"
      "${CMAKE_SOURCE_DIR}/tests/loader/check_eventkit_transactions.py"
      "$<TARGET_FILE:mine>" "${CMAKE_BINARY_DIR}/runtime" "${MINE_GUEST_CLANG}"
      "${MINE_ARM64_CLANG}" "${MINE_GUEST_LD}")
    set_tests_properties(eventkit_transactions PROPERTIES TIMEOUT 120)
    add_test(NAME javascriptcore_values COMMAND "${Python3_EXECUTABLE}"
      "${CMAKE_SOURCE_DIR}/tests/loader/check_javascriptcore_values.py"
      "$<TARGET_FILE:mine>" "${CMAKE_BINARY_DIR}/runtime" "${MINE_GUEST_CLANG}"
      "${MINE_ARM64_CLANG}" "${MINE_GUEST_LD}")
    set_tests_properties(javascriptcore_values PROPERTIES TIMEOUT 60)
    add_test(NAME vt_frame_silo COMMAND "${Python3_EXECUTABLE}" -B
      "${CMAKE_SOURCE_DIR}/tests/loader/check_vt_frame_silo.py"
      "$<TARGET_FILE:mine>" "${CMAKE_BINARY_DIR}/runtime" "${MINE_GUEST_CLANG}"
      "${MINE_ARM64_CLANG}" "${MINE_GUEST_LD}" "${CMAKE_BINARY_DIR}/probes/vt_frame_silo")
    set_tests_properties(vt_frame_silo PROPERTIES TIMEOUT 60)
    add_test(NAME text_content_layout COMMAND "${Python3_EXECUTABLE}" -B
      "${CMAKE_SOURCE_DIR}/tests/loader/check_text_content_layout.py"
      "$<TARGET_FILE:mine>" "${CMAKE_BINARY_DIR}/runtime" "${MINE_GUEST_CLANG}"
      "${MINE_ARM64_CLANG}" "${MINE_GUEST_LD}" "${CMAKE_BINARY_DIR}/probes/text_content_layout")
    set_tests_properties(text_content_layout PROPERTIES TIMEOUT 60)
    add_test(NAME cf_proxy_pac COMMAND "${Python3_EXECUTABLE}" -B
      "${CMAKE_SOURCE_DIR}/tests/loader/check_cf_proxy_pac.py"
      "$<TARGET_FILE:mine>" "${CMAKE_BINARY_DIR}" "${MINE_GUEST_CLANG}"
      "${MINE_ARM64_CLANG}" "${MINE_GUEST_LD}")
    set_tests_properties(cf_proxy_pac PROPERTIES TIMEOUT 40)
    add_test(NAME xar_write COMMAND "${Python3_EXECUTABLE}" -B
      "${CMAKE_SOURCE_DIR}/tests/loader/check_xar_write.py"
      "$<TARGET_FILE:mine>" "${CMAKE_BINARY_DIR}" "${MINE_GUEST_CLANG}"
      "${MINE_ARM64_CLANG}" "${MINE_GUEST_LD}")
    set_tests_properties(xar_write PROPERTIES TIMEOUT 45)
    add_test(NAME coreimage_color_cube COMMAND "${Python3_EXECUTABLE}"
      "${CMAKE_SOURCE_DIR}/tests/loader/check_coreimage_color_cube.py"
      "$<TARGET_FILE:mine>" "${CMAKE_BINARY_DIR}/runtime" "${MINE_GUEST_CLANG}"
      "${MINE_ARM64_CLANG}" "${MINE_GUEST_LD}")
    set_tests_properties(coreimage_color_cube PROPERTIES TIMEOUT 70)
    add_test(NAME coreimage_convolution COMMAND "${Python3_EXECUTABLE}"
      "${CMAKE_SOURCE_DIR}/tests/loader/check_coreimage_convolution.py"
      "$<TARGET_FILE:mine>" "${CMAKE_BINARY_DIR}/runtime" "${MINE_GUEST_CLANG}"
      "${MINE_ARM64_CLANG}" "${MINE_GUEST_LD}")
    set_tests_properties(coreimage_convolution PROPERTIES TIMEOUT 90)
    add_test(NAME background_assets COMMAND "${Python3_EXECUTABLE}"
      "${CMAKE_SOURCE_DIR}/tests/loader/check_background_assets.py"
      "$<TARGET_FILE:mine>" "${CMAKE_BINARY_DIR}/runtime" "${MINE_GUEST_CLANG}"
      "${MINE_ARM64_CLANG}" "${MINE_GUEST_LD}")
    set_tests_properties(background_assets PROPERTIES TIMEOUT 100)
    add_test(NAME asset_reader_main10 COMMAND "${Python3_EXECUTABLE}"
      "${CMAKE_SOURCE_DIR}/tests/loader/check_asset_reader_main10.py"
      "$<TARGET_FILE:mine>" "${CMAKE_BINARY_DIR}/runtime" "${MINE_GUEST_CLANG}"
      "${MINE_ARM64_CLANG}" "${MINE_GUEST_LD}")
    set_tests_properties(asset_reader_main10 PROPERTIES TIMEOUT 120 SKIP_RETURN_CODE 77)
    add_test(NAME appkit_window_lookup COMMAND "${Python3_EXECUTABLE}"
      "${CMAKE_SOURCE_DIR}/tests/loader/check_appkit_window_lookup.py"
      "$<TARGET_FILE:mine>" "${CMAKE_BINARY_DIR}/runtime" "${MINE_GUEST_CLANG}"
      "${MINE_ARM64_CLANG}" "${MINE_GUEST_LD}")
    set_tests_properties(appkit_window_lookup PROPERTIES TIMEOUT 40)
    add_test(NAME appkit_distributed_activity COMMAND "${Python3_EXECUTABLE}"
      "${CMAKE_SOURCE_DIR}/tests/loader/check_appkit_distributed_activity.py"
      "$<TARGET_FILE:mine>" "${CMAKE_BINARY_DIR}/runtime" "${MINE_GUEST_CLANG}"
      "${MINE_ARM64_CLANG}" "${MINE_GUEST_LD}")
    set_tests_properties(appkit_distributed_activity PROPERTIES TIMEOUT 45)
    add_test(NAME netservice_publish COMMAND "${Python3_EXECUTABLE}"
      "${CMAKE_SOURCE_DIR}/tests/integration/netservice_publish.py"
      --mine "$<TARGET_FILE:mine>" --runtime "${CMAKE_BINARY_DIR}/runtime"
      --clang-x86 "${MINE_GUEST_CLANG}" --clang-arm "${MINE_ARM64_CLANG}"
      --ld "${MINE_GUEST_LD}" --objc-headers "${CMAKE_BINARY_DIR}/objc-headers")
    set_tests_properties(netservice_publish PROPERTIES TIMEOUT 90 SKIP_RETURN_CODE 77)
  endif()
  add_test(NAME arm64_exclusive_fused COMMAND "${Python3_EXECUTABLE}"
    "${CMAKE_SOURCE_DIR}/tests/loader/check_arm64_exclusive_fused.py"
    "$<TARGET_FILE:mine>" "${CMAKE_BINARY_DIR}/runtime")
  set_tests_properties(arm64_exclusive_fused PROPERTIES TIMEOUT 120 SKIP_RETURN_CODE 77)
  # D-Bus/GLib introspection modules are supplied by the desktop distribution.
  find_program(MINE_DESKTOP_TEST_PYTHON NAMES python3 HINTS /usr/bin REQUIRED)
  add_test(NAME status_item COMMAND "${MINE_DESKTOP_TEST_PYTHON}"
    "${CMAKE_SOURCE_DIR}/tests/integration/status_item.py"
    --mine "$<TARGET_FILE:mine>" --probe "${CMAKE_BINARY_DIR}/probes/status_item")
  set_tests_properties(status_item PROPERTIES TIMEOUT 30)
  # These tests reference installed OFL Noto fonts through a private FcConfig;
  # no font resources are copied into Mine or its test artifacts.
  set(MINE_TEST_NOTO_SANS "/usr/share/fonts/noto/NotoSans-Regular.ttf" CACHE FILEPATH "Installed Noto Sans fixture font")
  set(MINE_TEST_NOTO_CJK "/usr/share/fonts/noto-cjk/NotoSansCJK-Regular.ttc" CACHE FILEPATH "Installed Noto CJK fixture font")
  set(MINE_TEST_CANTARELL_VF "/usr/share/fonts/cantarell/Cantarell-VF.otf" CACHE FILEPATH "Installed OFL variable font fixture")
  add_executable(mine-font-data-test tests/loader/font_data.cpp src/platform/ui_gpu.cpp "${MINE_GRAPHEME_HEADER}")
  target_include_directories(mine-font-data-test PRIVATE "${CMAKE_BINARY_DIR}/framework-tables")
  target_link_libraries(mine-font-data-test PRIVATE freetype mine_harfbuzz PkgConfig::MINE_FONT_DISCOVERY PkgConfig::MINE_EGL Threads::Threads)
  set_target_properties(mine-font-data-test PROPERTIES RUNTIME_OUTPUT_DIRECTORY "${CMAKE_BINARY_DIR}/bin")
  add_test(NAME font_data_native COMMAND mine-font-data-test "${MINE_TEST_NOTO_SANS}" "${MINE_TEST_NOTO_CJK}" "${MINE_TEST_CANTARELL_VF}")
  set_tests_properties(font_data_native PROPERTIES TIMEOUT 30 SKIP_RETURN_CODE 77)
  set(MINE_TEST_NOTO_ARABIC "/usr/share/fonts/noto/NotoSansArabic-Regular.ttf" CACHE FILEPATH "Installed OFL Arabic font fixture")
  add_test(NAME coretext_guest COMMAND "${Python3_EXECUTABLE}"
    "${CMAKE_SOURCE_DIR}/tests/loader/check_coretext.py"
    "$<TARGET_FILE:mine>" "${CMAKE_BINARY_DIR}/runtime"
    "${CMAKE_BINARY_DIR}/probes/coretext_font" "${CMAKE_BINARY_DIR}/probes/coretext_layout"
    "${MINE_TEST_NOTO_SANS}" "${MINE_TEST_NOTO_CJK}" "${MINE_TEST_NOTO_ARABIC}" "${MINE_TEST_CANTARELL_VF}")
  set_tests_properties(coretext_guest PROPERTIES TIMEOUT 45 SKIP_RETURN_CODE 77)
  add_test(NAME coretext_character_set_guest COMMAND "${Python3_EXECUTABLE}"
    "${CMAKE_SOURCE_DIR}/tests/loader/check_character_set.py"
    "$<TARGET_FILE:mine>" "${CMAKE_BINARY_DIR}/runtime" "${CMAKE_BINARY_DIR}/probes/coretext_character_set"
    "${MINE_TEST_NOTO_SANS}" "${MINE_TEST_NOTO_CJK}")
  set_tests_properties(coretext_character_set_guest PROPERTIES TIMEOUT 30 SKIP_RETURN_CODE 77)
  add_executable(mine-font-fallback-test tests/loader/font_fallback.cpp src/platform/ui_gpu.cpp "${MINE_GRAPHEME_HEADER}")
  target_include_directories(mine-font-fallback-test PRIVATE "${CMAKE_BINARY_DIR}/framework-tables")
  target_link_libraries(mine-font-fallback-test PRIVATE freetype mine_harfbuzz PkgConfig::MINE_FONT_DISCOVERY PkgConfig::MINE_EGL Threads::Threads)
  set_target_properties(mine-font-fallback-test PROPERTIES RUNTIME_OUTPUT_DIRECTORY "${CMAKE_BINARY_DIR}/bin")
  add_test(NAME font_fallback_native COMMAND mine-font-fallback-test "${MINE_TEST_NOTO_SANS}" "${MINE_TEST_NOTO_CJK}")
  set_tests_properties(font_fallback_native PROPERTIES TIMEOUT 20 SKIP_RETURN_CODE 77)
  add_executable(mine-ui-gpu-fonts-test tests/loader/ui_gpu_fonts.cpp src/platform/ui_gpu.cpp "${MINE_GRAPHEME_HEADER}")
  target_include_directories(mine-ui-gpu-fonts-test PRIVATE "${CMAKE_BINARY_DIR}/framework-tables")
  target_link_libraries(mine-ui-gpu-fonts-test PRIVATE freetype mine_harfbuzz PkgConfig::MINE_FONT_DISCOVERY PkgConfig::MINE_EGL Threads::Threads)
  set_target_properties(mine-ui-gpu-fonts-test PROPERTIES RUNTIME_OUTPUT_DIRECTORY "${CMAKE_BINARY_DIR}/bin")
  add_test(NAME ui_gpu_fonts_native COMMAND mine-ui-gpu-fonts-test "${MINE_TEST_NOTO_SANS}" "${MINE_TEST_NOTO_CJK}")
  set_tests_properties(ui_gpu_fonts_native PROPERTIES TIMEOUT 30 SKIP_RETURN_CODE 77)
  add_test(NAME font_fallback_guest COMMAND "${Python3_EXECUTABLE}"
    "${CMAKE_SOURCE_DIR}/tests/loader/check_font_fallback.py"
    "$<TARGET_FILE:mine>" "${CMAKE_BINARY_DIR}/runtime" "${CMAKE_BINARY_DIR}/probes/font_fallback"
    "${MINE_TEST_NOTO_SANS}" "${MINE_TEST_NOTO_CJK}")
  set_tests_properties(font_fallback_guest PROPERTIES TIMEOUT 30 SKIP_RETURN_CODE 77)
endif()
install(TARGETS mine RUNTIME DESTINATION bin)
pkg_check_modules(MINE_WEBKIT REQUIRED IMPORTED_TARGET webkit2gtk-4.1>=2.42)
pkg_check_modules(MINE_WORKSPACE REQUIRED IMPORTED_TARGET gio-2.0 gio-unix-2.0 gtk+-3.0)
target_sources(mine_core PRIVATE src/platform/user_notifications.cpp)
target_sources(mine_core PRIVATE src/platform/color_picker.cpp)
target_sources(mine_core PRIVATE src/platform/local_auth.cpp)
pkg_check_modules(MINE_BT_JSON REQUIRED IMPORTED_TARGET json-glib-1.0 bluez)
target_sources(mine_core PRIVATE src/platform/bluetooth.cpp)
pkg_check_modules(MINE_MIDI REQUIRED IMPORTED_TARGET alsa)
target_sources(mine_core PRIVATE src/platform/midi.cpp)
pkg_check_modules(MINE_SECCOMP REQUIRED IMPORTED_TARGET libseccomp)
target_link_libraries(mine_core PRIVATE PkgConfig::MINE_SECCOMP)
target_sources(mine_core PRIVATE src/platform/sandbox.cpp src/platform/terminal.cpp src/platform/force_feedback.cpp)
pkg_check_modules(MINE_PKCS11 REQUIRED IMPORTED_TARGET p11-kit-1)
pkg_check_modules(MINE_ENCHANT REQUIRED IMPORTED_TARGET enchant-2)
target_link_libraries(mine_core PRIVATE PkgConfig::MINE_ENCHANT)
target_sources(mine_core PRIVATE src/bridge/bootstrap_channel.cpp)
target_sources(mine_core PRIVATE src/platform/token_watcher.cpp src/platform/spelling.cpp src/platform/gamepad.cpp)
target_link_libraries(mine_core PRIVATE PkgConfig::MINE_PKCS11)
target_link_libraries(mine_core PRIVATE PkgConfig::MINE_MIDI)
target_link_libraries(mine_core PRIVATE PkgConfig::MINE_BT_JSON)
install(FILES src/platform/org.mine.local-authentication.policy DESTINATION share/polkit-1/actions)
target_link_libraries(mine_core PRIVATE PkgConfig::MINE_WORKSPACE)
add_executable(mine-web-render src/platform/web_render.c src/platform/web_session.c)
set_target_properties(mine-web-render PROPERTIES RUNTIME_OUTPUT_DIRECTORY "${CMAKE_BINARY_DIR}/bin")
target_link_libraries(mine-web-render PRIVATE PkgConfig::MINE_WEBKIT)
install(TARGETS mine-web-render RUNTIME DESTINATION bin)
# Public WPEPlatform exposes DMA-BUFs and native input events. WebKitGTK stays
# available for hosts without WPE and for explicit CPU snapshot consumers.
pkg_check_modules(MINE_WPE_SYSTEM QUIET IMPORTED_TARGET wpe-webkit-2.0>=2.54)
set(MINE_WPE_LOCKED_PREFIX "${CMAKE_SOURCE_DIR}/.cache/host-wpe/wpewebkit-2.54.2-1-x86_64/usr")
if(EXISTS "${MINE_WPE_LOCKED_PREFIX}/lib/libWPEWebKit-2.0.so.1")
  set(MINE_WPE_DEFAULT_PREFIX "${MINE_WPE_LOCKED_PREFIX}")
else()
  set(MINE_WPE_DEFAULT_PREFIX "")
endif()
# Older FindPkgConfig probes used the same PREFIX cache key as this user
# option. Migrate only their INTERNAL entry; an explicitly empty PATH still
# means the user has disabled the optional dependency prefix.
get_property(MINE_WPE_OLD_PREFIX_TYPE CACHE MINE_WPE_PREFIX PROPERTY TYPE)
if(MINE_WPE_OLD_PREFIX_TYPE STREQUAL "INTERNAL")
  unset(MINE_WPE_PREFIX CACHE)
  unset(MINE_WPE_PREFIX)
endif()
unset(MINE_WPE_OLD_PREFIX_TYPE)
set(MINE_WPE_PREFIX "${MINE_WPE_DEFAULT_PREFIX}" CACHE PATH "Optional WPE prefix when no system WPE >=2.54 is installed; tools/fetch_wpe.py prepares the locked prefix")
if(MINE_WPE_SYSTEM_FOUND OR MINE_WPE_PREFIX)
  pkg_check_modules(MINE_WPE_BASE REQUIRED IMPORTED_TARGET glib-2.0 gobject-2.0 gio-2.0 libsoup-3.0 cairo xkbcommon)
  if(MINE_WPE_SYSTEM_FOUND)
    add_executable(mine-web-render-wpe src/platform/web_session_wpe.c)
    target_link_libraries(mine-web-render-wpe PRIVATE PkgConfig::MINE_WPE_SYSTEM PkgConfig::MINE_WPE_BASE)
    set_target_properties(mine-web-render-wpe PROPERTIES RUNTIME_OUTPUT_DIRECTORY "${CMAKE_BINARY_DIR}/bin")
    install(TARGETS mine-web-render-wpe RUNTIME DESTINATION bin)
  else()
    find_program(MINE_WPE_BWRAP bwrap)
    find_path(MINE_WPE_INCLUDE wpe/webkit.h PATHS "${MINE_WPE_PREFIX}/include/wpe-webkit-2.0" NO_DEFAULT_PATH REQUIRED)
    find_path(MINE_WPE_PLATFORM_INCLUDE wpe/wpe-platform.h PATHS "${MINE_WPE_PREFIX}/include/wpe-webkit-2.0/wpe-platform" NO_DEFAULT_PATH REQUIRED)
    find_library(MINE_WPE_LIBRARY NAMES WPEWebKit-2.0 PATHS "${MINE_WPE_PREFIX}/lib" NO_DEFAULT_PATH REQUIRED)
    if(MINE_WPE_BWRAP)
      set(MINE_WPE_PAYLOAD "${CMAKE_BINARY_DIR}/host-wpe")
      file(SHA256 "${MINE_WPE_LIBRARY}" MINE_WPE_LIBRARY_SHA256)
      set(MINE_WPE_METADATA "${CMAKE_BINARY_DIR}/wpe-prefix-metadata.json")
      file(CONFIGURE OUTPUT "${MINE_WPE_METADATA}" CONTENT "{\n  \"library_sha256\": \"${MINE_WPE_LIBRARY_SHA256}\",\n  \"minimum_public_api\": \"2.54\"\n}\n")
      set(MINE_WPE_LICENSE_COMMANDS)
      if(EXISTS "${MINE_WPE_PREFIX}/share/licenses")
        list(APPEND MINE_WPE_LICENSE_COMMANDS COMMAND "${CMAKE_COMMAND}" -E copy_directory "${MINE_WPE_PREFIX}/share/licenses" "${MINE_WPE_PAYLOAD}/share/licenses")
      endif()
      set(MINE_WPE_LOCK_COMMANDS)
      if(EXISTS "${MINE_WPE_PREFIX}/../MINE-WPE-DEPENDENCY.json")
        list(APPEND MINE_WPE_LOCK_COMMANDS COMMAND "${CMAKE_COMMAND}" -E copy_if_different "${MINE_WPE_PREFIX}/../MINE-WPE-DEPENDENCY.json" "${MINE_WPE_PAYLOAD}/dependency-lock.json")
      endif()
      add_custom_command(OUTPUT "${MINE_WPE_PAYLOAD}/.ready"
        COMMAND "${CMAKE_COMMAND}" -E make_directory "${MINE_WPE_PAYLOAD}"
        COMMAND "${CMAKE_COMMAND}" -E copy_directory "${MINE_WPE_PREFIX}/lib" "${MINE_WPE_PAYLOAD}/lib"
        ${MINE_WPE_LICENSE_COMMANDS} ${MINE_WPE_LOCK_COMMANDS}
        COMMAND "${CMAKE_COMMAND}" -E copy_if_different "${MINE_WPE_METADATA}" "${MINE_WPE_PAYLOAD}/metadata.json"
        COMMAND "${CMAKE_COMMAND}" -E touch "${MINE_WPE_PAYLOAD}/.ready"
        DEPENDS "${MINE_WPE_LIBRARY}" "${MINE_WPE_METADATA}" VERBATIM)
      add_custom_target(mine-wpe-runtime DEPENDS "${MINE_WPE_PAYLOAD}/.ready")
      add_executable(mine-web-render-wpe src/platform/web_session_wpe.c)
      add_dependencies(mine-web-render-wpe mine-wpe-runtime)
      target_include_directories(mine-web-render-wpe PRIVATE "${MINE_WPE_INCLUDE}" "${MINE_WPE_PLATFORM_INCLUDE}")
      target_link_libraries(mine-web-render-wpe PRIVATE "${MINE_WPE_LIBRARY}" PkgConfig::MINE_WPE_BASE)
      include(GNUInstallDirs)
      file(RELATIVE_PATH MINE_WPE_INSTALL_RELATIVE "${CMAKE_INSTALL_PREFIX}/bin" "${CMAKE_INSTALL_FULL_LIBDIR}/mine/wpe")
      set_target_properties(mine-web-render-wpe PROPERTIES OUTPUT_NAME mine-web-render-wpe-native
        RUNTIME_OUTPUT_DIRECTORY "${CMAKE_BINARY_DIR}/bin" BUILD_WITH_INSTALL_RPATH TRUE
        INSTALL_RPATH "$ORIGIN/../host-wpe/lib;$ORIGIN/${MINE_WPE_INSTALL_RELATIVE}/lib")
      configure_file(src/platform/web_wpe_launcher.sh.in "${CMAKE_BINARY_DIR}/bin/mine-web-render-wpe" @ONLY)
      file(CHMOD "${CMAKE_BINARY_DIR}/bin/mine-web-render-wpe" PERMISSIONS OWNER_READ OWNER_WRITE OWNER_EXECUTE GROUP_READ GROUP_EXECUTE WORLD_READ WORLD_EXECUTE)
      install(TARGETS mine-web-render-wpe RUNTIME DESTINATION bin)
      install(PROGRAMS "${CMAKE_BINARY_DIR}/bin/mine-web-render-wpe" DESTINATION bin)
      install(DIRECTORY "${MINE_WPE_PAYLOAD}/" DESTINATION "${CMAKE_INSTALL_LIBDIR}/mine/wpe" USE_SOURCE_PERMISSIONS PATTERN ".ready" EXCLUDE)
    else()
      message(STATUS "WPE prefix needs bubblewrap; retaining the GTK browser backend")
    endif()
  endif()
  if(TARGET mine-web-render-wpe)
    add_dependencies(mine mine-web-render-wpe)
  endif()
endif()

find_package(KF6StatusNotifierItem 6.14 REQUIRED)
find_package(KF6WindowSystem 6.0 REQUIRED)
find_package(Qt6 REQUIRED COMPONENTS DBus)
if(BUILD_TESTING)
  add_executable(mine-wayland-capture tests/integration/wayland_capture.cpp)
  target_link_libraries(mine-wayland-capture PRIVATE Qt6::Gui Qt6::DBus Threads::Threads)
  set_target_properties(mine-wayland-capture PROPERTIES RUNTIME_OUTPUT_DIRECTORY "${CMAKE_BINARY_DIR}/bin")
endif()
add_executable(mine-status-item src/platform/status_item.cpp)
find_package(LayerShellQt 6.6 QUIET)
if(TARGET LayerShellQt::Interface)
  pkg_check_modules(MINE_STATUS_WAYLAND REQUIRED IMPORTED_TARGET wayland-client)
  target_link_libraries(mine-status-item PRIVATE LayerShellQt::Interface PkgConfig::MINE_STATUS_WAYLAND)
  target_compile_definitions(mine-status-item PRIVATE MINE_HAVE_LAYER_SHELL_QT=1)
endif()
target_include_directories(mine-status-item PRIVATE "${CMAKE_SOURCE_DIR}/sdk/include/mine")
set_target_properties(mine-status-item PROPERTIES RUNTIME_OUTPUT_DIRECTORY "${CMAKE_BINARY_DIR}/bin")
target_link_libraries(mine-status-item PRIVATE KF6::StatusNotifierItem KF6::WindowSystem Qt6::DBus)
install(TARGETS mine-status-item RUNTIME DESTINATION bin)
install(FILES src/platform/status_item.cpp sdk/include/mine/status_abi.h sdk/include/mine/window_abi.h cmake/status-item/CMakeLists.txt
  DESTINATION share/mine/upstream/mine/status-item)
install(FILES third_party/licenses/KStatusNotifierItem-LGPL-2.0.txt
  third_party/licenses/LayerShellQt-NOTICE.txt
  third_party/licenses/Qt-LGPL-3.0.txt third_party/licenses/GPL-2.0.txt
  third_party/licenses/GPL-3.0.txt third_party/licenses/GLib-LGPL-2.1.txt DESTINATION share/licenses/mine)
pkg_check_modules(MINE_OFFICE_XML REQUIRED IMPORTED_TARGET libxml-2.0>=2.13)
add_executable(mine-office-import src/platform/office_import.cpp)
target_link_libraries(mine-office-import PRIVATE PkgConfig::MINE_ARCHIVE PkgConfig::MINE_OFFICE_XML)
set_target_properties(mine-office-import PROPERTIES RUNTIME_OUTPUT_DIRECTORY "${CMAKE_BINARY_DIR}/bin")
install(TARGETS mine-office-import RUNTIME DESTINATION bin)
add_dependencies(mine mine_pdf_engine mine-office-import mine-web-render mine-status-item)
install(FILES third_party/licenses/FreeType.txt third_party/licenses/HarfBuzz.txt DESTINATION share/licenses/mine)
install(FILES third_party/licenses/libglvnd.txt DESTINATION share/licenses/mine)
install(FILES third_party/recipes/freetype.json third_party/recipes/harfbuzz.json DESTINATION share/mine/upstream/recipes)
install(DIRECTORY "${MINE_FREETYPE_SOURCE}/" DESTINATION share/mine/upstream/freetype)
install(DIRECTORY "${MINE_HARFBUZZ_SOURCE}/" DESTINATION share/mine/upstream/harfbuzz)
install(DIRECTORY "${MINE_CURL_SOURCE}/" DESTINATION share/mine/upstream/curl)
install(DIRECTORY "${MINE_MBEDTLS_SOURCE}/" DESTINATION share/mine/upstream/mbedtls)
install(DIRECTORY third_party/public-suffix/ DESTINATION share/mine/upstream/public-suffix)
install(FILES third_party/licenses/curl.txt third_party/licenses/MbedTLS.txt third_party/licenses/PublicSuffix.txt DESTINATION share/licenses/mine)
install(FILES third_party/libnatpmp/LICENSE DESTINATION share/licenses/mine RENAME libnatpmp.txt)
install(FILES cmake/network.cmake tools/build_suffixes.py third_party/recipes/curl.json third_party/recipes/mbedtls.json third_party/recipes/public-suffix-list.json DESTINATION share/mine/upstream/recipes)
install(FILES tools/build_curl.py tools/build_cups.py third_party/recipes/curl-guest.json third_party/recipes/cups.json third_party/recipes/quirc.json DESTINATION share/mine/upstream/recipes)
install(FILES third_party/patches/cups-no-dnssd-queues.patch DESTINATION share/mine/upstream/patches)
install(FILES src/runtime/cups/tls.c DESTINATION share/mine/upstream/cups)
install(FILES third_party/patches/curl-mine-guest-posix.patch DESTINATION share/mine/upstream/mine/patches)
install(DIRECTORY src/runtime/curl/ DESTINATION share/mine/upstream/mine/curl)
install(DIRECTORY src/runtime/bsm/ DESTINATION share/mine/upstream/mine/bsm)
install(DIRECTORY src/runtime/xpc/ DESTINATION share/mine/upstream/mine/xpc)
install(DIRECTORY src/runtime/pmenergy/ DESTINATION share/mine/upstream/mine/pmenergy)
install(DIRECTORY src/runtime/pmsample/ DESTINATION share/mine/upstream/mine/pmsample)
install(DIRECTORY src/runtime/mobilegestalt/ DESTINATION share/mine/upstream/mine/mobilegestalt)
install(DIRECTORY "${CMAKE_BINARY_DIR}/curl-guest-source/include/curl" DESTINATION share/mine/sdk/include
  FILES_MATCHING PATTERN "*.h")
install(DIRECTORY "${CMAKE_BINARY_DIR}/runtime/" DESTINATION lib/mine/runtime
  PATTERN "System/Library/Fonts" EXCLUDE)
install(DIRECTORY sdk/ DESTINATION share/mine/sdk)
install(DIRECTORY src/frameworks/ DESTINATION share/mine/upstream/mine/frameworks)
install(DIRECTORY third_party/unicode-graphemes/ DESTINATION share/mine/upstream/unicode-graphemes)
install(FILES tools/build_graphemes.py third_party/recipes/unicode-graphemes.json DESTINATION share/mine/upstream/recipes)
install(FILES third_party/licenses/Unicode.txt third_party/licenses/CLDR.txt DESTINATION share/licenses/mine)
install(DIRECTORY "${MINE_LIBUNWIND_SOURCE}/include/" DESTINATION share/mine/sdk/include)
install(DIRECTORY "${MINE_LIBCXX_SOURCE}/include/" DESTINATION share/mine/sdk/include/c++/v1
  PATTERN "*.in" EXCLUDE PATTERN "CMakeLists.txt" EXCLUDE)
install(DIRECTORY "${CMAKE_BINARY_DIR}/cxx-headers/" DESTINATION share/mine/sdk/include/c++/v1)
install(FILES "${MINE_LIBCXXABI_SOURCE}/include/cxxabi.h" "${MINE_LIBCXXABI_SOURCE}/include/__cxxabi_config.h"
  DESTINATION share/mine/sdk/include/c++/v1)
install(FILES "${CMAKE_BINARY_DIR}/guest-objects/libHost.tbd" DESTINATION share/mine/sdk/lib)
install(FILES "${CMAKE_BINARY_DIR}/guest-objects/libCrashReporterClient.a" DESTINATION share/mine/sdk/lib)
install(FILES LICENSE THIRD_PARTY_NOTICES.md DESTINATION share/licenses/mine)
install(FILES third_party/licenses/YAMNet-Apache-2.0.txt third_party/licenses/NumPy-1.26.4.txt
  third_party/licenses/SoundAnalysis-NOTICE.txt DESTINATION share/licenses/mine)
install(FILES third_party/recipes/soundanalysis-yamnet.json tools/prepare_sound_classifier.py
  DESTINATION share/mine/upstream/recipes)
install(FILES third_party/recipes/vision-efficientdet.json tools/prepare_vision_detector.py
  DESTINATION share/mine/upstream/recipes)
install(FILES third_party/licenses/LLVM.txt DESTINATION share/licenses/mine)
install(FILES third_party/recipes/compiler-rt-c-personality.json DESTINATION share/mine/upstream/recipes)
install(DIRECTORY "${MINE_COMPILER_RT_SOURCE}/lib/builtins/" DESTINATION share/mine/upstream/compiler-rt/lib/builtins)
install(FILES third_party/licenses/Apple-Libc.txt DESTINATION share/licenses/mine)
install(FILES third_party/licenses/Swift-Blocks.txt DESTINATION share/licenses/mine)
install(FILES third_party/licenses/Apple-ObjC.txt DESTINATION share/licenses/mine)
install(FILES "${MINE_ZLIB_SOURCE}/zlib.h" "${MINE_ZLIB_SOURCE}/zconf.h" DESTINATION share/mine/sdk/include)
install(FILES third_party/licenses/zlib.txt third_party/licenses/lzfse.txt DESTINATION share/licenses/mine)
install(FILES third_party/recipes/lzfse.json DESTINATION share/mine/upstream/recipes)
install(FILES "${MINE_EXPAT_SOURCE}/lib/expat.h" "${MINE_EXPAT_SOURCE}/lib/expat_external.h" DESTINATION share/mine/sdk/include)
install(FILES third_party/licenses/Expat.txt DESTINATION share/licenses/mine)
install(FILES third_party/recipes/expat.json DESTINATION share/mine/upstream/recipes)
install(DIRECTORY "${MINE_LIBXML2_SOURCE}/include/libxml/" DESTINATION share/mine/sdk/include/libxml
        FILES_MATCHING PATTERN "*.h")
install(FILES "${CMAKE_BINARY_DIR}/guest-libxml2/libxml/xmlversion.h" DESTINATION share/mine/sdk/include/libxml)
install(FILES third_party/recipes/libxml2-guest.json DESTINATION share/mine/upstream/recipes)
install(FILES third_party/licenses/ncurses.txt third_party/licenses/libedit.txt third_party/licenses/MPL-2.0.txt
  third_party/licenses/liblzma.txt DESTINATION share/licenses/mine)
install(FILES "${MINE_BZIP2_SOURCE}/bzlib.h" DESTINATION share/mine/sdk/include)
install(FILES third_party/licenses/bzip2.txt DESTINATION share/licenses/mine)
install(FILES "${MINE_SQLITE_SOURCE}/sqlite3.h" "${MINE_SQLITE_SOURCE}/sqlite3ext.h" DESTINATION share/mine/sdk/include)
install(FILES third_party/licenses/SQLite.txt DESTINATION share/licenses/mine)
install(FILES third_party/licenses/Little-CMS.txt DESTINATION share/licenses/mine)
install(FILES third_party/recipes/lcms2-guest.json DESTINATION share/mine/upstream/recipes)
install(FILES third_party/recipes/sqlite.json DESTINATION share/mine/upstream/recipes)
install(FILES "${MINE_SQLITE_SOURCE}/sqlite3.c" "${MINE_SQLITE_SOURCE}/sqlite3.h"
  "${MINE_SQLITE_SOURCE}/sqlite3ext.h" DESTINATION share/mine/upstream/sqlite)
install(FILES third_party/licenses/OpenLibm.md DESTINATION share/licenses/mine)
install(FILES third_party/licenses/OpenSSL.txt DESTINATION share/licenses/mine)
install(FILES third_party/licenses/Cocotron-reference.txt DESTINATION share/licenses/mine)
install(FILES third_party/recipes/openlibm.json DESTINATION share/mine/upstream/recipes)
install(DIRECTORY "${MINE_MATH_SOURCE}/src" "${MINE_MATH_SOURCE}/include"
  "${MINE_MATH_SOURCE}/amd64" "${MINE_MATH_SOURCE}/i387" "${MINE_MATH_SOURCE}/ld80" "${MINE_MATH_SOURCE}/bsdsrc"
  DESTINATION share/mine/upstream/openlibm)
install(FILES "${MINE_MATH_SOURCE}/LICENSE.md" DESTINATION share/mine/upstream/openlibm)
install(DIRECTORY "${CMAKE_BINARY_DIR}/icu-source/icuSources/common/unicode/"
  "${CMAKE_BINARY_DIR}/icu-source/icuSources/i18n/unicode/" DESTINATION share/mine/sdk/include/unicode
  FILES_MATCHING PATTERN "*.h")
install(DIRECTORY "${CMAKE_BINARY_DIR}/icu-source/" DESTINATION share/mine/upstream/icu)
install(FILES third_party/licenses/ICU.html third_party/licenses/ICU-Unicode.txt DESTINATION share/licenses/mine)
install(FILES third_party/recipes/icu.json DESTINATION share/mine/upstream/recipes)
install(FILES third_party/patches/icu-mine-platform.patch third_party/patches/icu-japanese-reiwa.patch
  DESTINATION share/mine/upstream/patches)
install(FILES "${CMAKE_BINARY_DIR}/icu-host/mine-data-build.json" DESTINATION share/mine/upstream/icu)
install(FILES src/runtime/iconv/iconv.c DESTINATION share/mine/upstream/mine/iconv)
foreach(sysvipc_input IN LISTS MINE_SYSVIPC_INPUTS)
  get_filename_component(sysvipc_directory "${sysvipc_input}" DIRECTORY)
  install(FILES "${sysvipc_input}" DESTINATION "share/mine/upstream/hsl-sysvipc/${sysvipc_directory}")
endforeach()
install(DIRECTORY src/runtime/icu/include/ DESTINATION share/mine/upstream/mine/icu/include)
install(FILES "${MINE_OBJC_TRAMPOLINES_SOURCE}/runtime/objc-blocktramps-x86_64.s"
  DESTINATION share/mine/upstream/objc4/runtime)
install(FILES "${MINE_BLOCKS_SOURCE}/src/BlocksRuntime/Block.h"
  "${MINE_BLOCKS_SOURCE}/src/BlocksRuntime/Block_private.h" DESTINATION share/mine/sdk/include)
install(FILES "${MINE_APPLE_LIBC_SOURCE}/gen/errlst.c" DESTINATION share/mine/upstream/apple-libc/gen)
install(FILES "${MINE_APPLE_LIBC_SOURCE}/gen/nftw.c" DESTINATION share/mine/upstream/apple-libc/gen)
install(FILES "${MINE_APPLE_LIBC_SOURCE}/gen/FreeBSD/readpassphrase.c"
  DESTINATION share/mine/upstream/apple-libc/gen/FreeBSD)
install(FILES "${MINE_APPLE_LIBC_SOURCE}/gen/FreeBSD/fmtcheck.c" DESTINATION share/mine/upstream/apple-libc/gen/FreeBSD)
install(FILES "${MINE_APPLE_LIBC_SOURCE}/stdlib/FreeBSD/random.c" DESTINATION share/mine/upstream/apple-libc/stdlib/FreeBSD)
install(FILES "${MINE_APPLE_LIBC_SOURCE}/net/FreeBSD/inet_net_ntop.c" "${MINE_APPLE_LIBC_SOURCE}/net/FreeBSD/inet_net_pton.c"
  DESTINATION share/mine/upstream/apple-libc/net/FreeBSD)
install(FILES "${MINE_APPLE_LIBC_SOURCE}/fbsdcompat/port_before.h" "${MINE_APPLE_LIBC_SOURCE}/fbsdcompat/port_after.h"
  DESTINATION share/mine/upstream/apple-libc/fbsdcompat)
install(FILES "${MINE_APPLE_LIBC_SOURCE}/stdlib/FreeBSD/tsearch.c" "${MINE_APPLE_LIBC_SOURCE}/stdlib/FreeBSD/tfind.c"
  "${MINE_APPLE_LIBC_SOURCE}/stdlib/FreeBSD/tdelete.c" "${MINE_APPLE_LIBC_SOURCE}/stdlib/FreeBSD/twalk.c"
  DESTINATION share/mine/upstream/apple-libc/stdlib/FreeBSD)
install(FILES "${MINE_APPLE_LIBC_SOURCE}/stdlib/FreeBSD/getopt.c"
  "${MINE_APPLE_LIBC_SOURCE}/stdlib/FreeBSD/getopt_long.c"
  DESTINATION share/mine/upstream/apple-libc/stdlib/FreeBSD)
install(DIRECTORY src/runtime/bsd/ DESTINATION share/mine/upstream/mine/bsd)
install(DIRECTORY "${CMAKE_BINARY_DIR}/dispatch-source/dispatch/" DESTINATION share/mine/sdk/include/dispatch
  FILES_MATCHING PATTERN "*.h")
install(FILES "${CMAKE_BINARY_DIR}/dispatch-source/os/object.h"
  "${CMAKE_BINARY_DIR}/dispatch-source/os/generic_base.h"
  "${CMAKE_BINARY_DIR}/dispatch-source/os/generic_unix_base.h" DESTINATION share/mine/sdk/include/os)
install(FILES third_party/sources.lock.json DESTINATION share/mine/upstream)
install(FILES third_party/recipes/libdispatch.json DESTINATION share/mine/upstream/recipes)
install(FILES third_party/patches/libdispatch-mine-platform.patch third_party/patches/libdispatch-mine-events.patch third_party/patches/libdispatch-mine-mach-send.patch third_party/patches/libdispatch-mine-resources.patch third_party/patches/libdispatch-mine-serial-executor.patch DESTINATION share/mine/upstream/patches)
install(DIRECTORY "${CMAKE_BINARY_DIR}/dispatch-source/" DESTINATION share/mine/upstream/libdispatch)
install(DIRECTORY src/runtime/dispatch/include/ DESTINATION share/mine/upstream/mine/dispatch/include)
install(FILES "${MINE_DISPATCH_SOURCE}/src/shims/generic_sys_queue.h" DESTINATION share/licenses/mine/libdispatch)
file(READ "${CMAKE_SOURCE_DIR}/third_party/recipes/objc4.json" OBJC_RECIPE)
string(JSON OBJC_HEADER_COUNT LENGTH "${OBJC_RECIPE}" public_headers)
math(EXPR OBJC_HEADER_LAST "${OBJC_HEADER_COUNT} - 1")
foreach(INDEX RANGE 0 ${OBJC_HEADER_LAST})
  string(JSON HEADER GET "${OBJC_RECIPE}" public_headers ${INDEX})
  install(FILES "${CMAKE_BINARY_DIR}/objc-headers/objc/${HEADER}" DESTINATION share/mine/sdk/include/objc)
endforeach()
install(DIRECTORY "${CMAKE_BINARY_DIR}/objc-source/" DESTINATION share/mine/upstream/objc4)
install(FILES "${MINE_DYLD_OBJC_SOURCE}/include/objc-shared-cache.h" DESTINATION share/mine/upstream/dyld/include)
install(FILES third_party/licenses/Apple-dyld.txt DESTINATION share/licenses/mine)
install(FILES third_party/recipes/objc4.json third_party/recipes/dyld-objc-header.json DESTINATION share/mine/upstream/recipes)
install(FILES third_party/patches/objc4-mine-platform.patch DESTINATION share/mine/upstream/patches)
install(FILES src/blocks/nsblock.mm DESTINATION share/mine/upstream/mine/blocks)

install(FILES "${MINE_CLIP_XML}" DESTINATION share/mine/upstream/wayland-protocols)
if(EXISTS "${MINE_ACTIVATION_XML}")
  install(FILES "${MINE_ACTIVATION_XML}" DESTINATION share/mine/upstream/wayland-protocols)
endif()
install(FILES third_party/licenses/stb.txt DESTINATION share/licenses/mine)
install(FILES third_party/stb-image/stb_image.h third_party/stb-image/stb_image_write.h DESTINATION share/mine/upstream/stb-image)
install(FILES third_party/recipes/stb-image.json third_party/recipes/stb-image-write.json DESTINATION share/mine/upstream/recipes)

# UI bridge public GPU-image descriptors are host-only; no Linux FD crosses the
# Darwin ABI. Standalone bridge probes compile the same real implementation.
foreach(_target mine-ui-gpu-bridge-test mine-ui-gpu-batch-test)
  if(TARGET ${_target})
    target_include_directories(${_target} PRIVATE "${CMAKE_SOURCE_DIR}/experimental/metal/include" "${MINE_DRM_INCLUDE}")
  endif()
endforeach()

install(FILES third_party/licenses/MIT-Kerberos.txt DESTINATION share/licenses/mine)
install(FILES third_party/recipes/gss-mit-system.json DESTINATION share/mine/upstream/recipes)
