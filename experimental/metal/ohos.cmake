# SPDX-License-Identifier: MIT
# The native loader crosses this library's boundary through the Metal C ABI.
set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)

find_package(LLVM CONFIG REQUIRED)
find_package(Clang CONFIG REQUIRED)
if(NOT LLVM_VERSION_MAJOR EQUAL 23)
  message(FATAL_ERROR "The admitted parser version is LLVM 23; got ${LLVM_PACKAGE_VERSION}")
endif()
find_path(MINE_SPIRVTOOLS_INCLUDE spirv-tools/libspirv.hpp REQUIRED)
find_library(MINE_SPIRVTOOLS_LIBRARY NAMES SPIRV-Tools REQUIRED)
find_path(MINE_DRM_INCLUDE drm_fourcc.h PATH_SUFFIXES libdrm drm REQUIRED)
find_path(MINE_MBEDTLS_INCLUDE mbedtls/sha256.h REQUIRED)
find_library(MINE_MBEDCRYPTO_LIBRARY NAMES mbedcrypto REQUIRED)
find_library(MINE_VULKAN_LIBRARY NAMES vulkan REQUIRED)

add_library(mine_metal_ohos SHARED
  src/air.cpp src/air_color.cpp src/metallib.cpp src/msl.cpp src/msl_preprocess.cpp
  src/graphics.cpp src/runtime.cpp ../../src/bridge/metal.cpp)
target_include_directories(mine_metal_ohos PRIVATE include)
target_include_directories(mine_metal_ohos SYSTEM PRIVATE
  vendor "${LLVM_INCLUDE_DIRS}" "${CLANG_INCLUDE_DIRS}" "${MINE_SPIRVTOOLS_INCLUDE}"
  "${MINE_DRM_INCLUDE}" "${MINE_MBEDTLS_INCLUDE}")
target_compile_options(mine_metal_ohos PRIVATE
  -ffixed-x18 -fvisibility=hidden -Wall -Wextra -Wno-missing-field-initializers)
if(NOT LLVM_ENABLE_RTTI)
  set_source_files_properties(src/air.cpp src/msl_preprocess.cpp PROPERTIES COMPILE_OPTIONS -fno-rtti)
endif()
target_link_libraries(mine_metal_ohos PRIVATE
  clangFrontend LLVMPasses LLVMIRReader "${MINE_SPIRVTOOLS_LIBRARY}"
  "${MINE_MBEDCRYPTO_LIBRARY}" "${MINE_VULKAN_LIBRARY}")
file(WRITE "${CMAKE_CURRENT_BINARY_DIR}/metal-ohos.exports"
  "{ global: mine_ohos_metal_symbol; local: *; };\n")
target_link_options(mine_metal_ohos PRIVATE
  "LINKER:--no-undefined" "LINKER:--version-script,${CMAKE_CURRENT_BINARY_DIR}/metal-ohos.exports")
install(TARGETS mine_metal_ohos LIBRARY DESTINATION lib)
