cmake_minimum_required(VERSION 3.24)
project(MineMetalExperimental VERSION 0.1.0 LANGUAGES C CXX)
if(CMAKE_SYSTEM_NAME STREQUAL "OHOS" OR CMAKE_CXX_COMPILER_TARGET MATCHES "-ohos$")
  include(ohos.cmake)
  return()
endif()
if(NOT CMAKE_SYSTEM_NAME STREQUAL "Linux")
  message(FATAL_ERROR "This experimental host backend currently targets Linux")
endif()
set(CMAKE_CXX_STANDARD 20)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
include(CTest)
include(GNUInstallDirs)
find_package(Threads REQUIRED)
find_package(OpenSSL REQUIRED COMPONENTS Crypto)
find_program(MINE_LLVM_CONFIG NAMES llvm-config-23 llvm-config REQUIRED)
execute_process(COMMAND "${MINE_LLVM_CONFIG}" --version OUTPUT_VARIABLE MINE_LLVM_VERSION
  OUTPUT_STRIP_TRAILING_WHITESPACE COMMAND_ERROR_IS_FATAL ANY)
if(NOT MINE_LLVM_VERSION MATCHES "^23\\.")
  message(FATAL_ERROR "The admitted parser version is LLVM23; got ${MINE_LLVM_VERSION}")
endif()
execute_process(COMMAND "${MINE_LLVM_CONFIG}" --includedir OUTPUT_VARIABLE MINE_LLVM_INCLUDE
  OUTPUT_STRIP_TRAILING_WHITESPACE COMMAND_ERROR_IS_FATAL ANY)
execute_process(COMMAND "${MINE_LLVM_CONFIG}" --libdir OUTPUT_VARIABLE MINE_LLVM_LIBDIR
  OUTPUT_STRIP_TRAILING_WHITESPACE COMMAND_ERROR_IS_FATAL ANY)
find_library(MINE_LLVM_LIBRARY NAMES LLVM-23 LLVM HINTS "${MINE_LLVM_LIBDIR}" REQUIRED)
find_path(MINE_SPIRVTOOLS_INCLUDE spirv-tools/libspirv.h REQUIRED)
find_library(MINE_SPIRVTOOLS_LIBRARY NAMES SPIRV-Tools REQUIRED)
set(MINE_SPIRV_ENUM_INCLUDE "${CMAKE_CURRENT_SOURCE_DIR}/vendor")
find_path(MINE_DRM_INCLUDE drm_fourcc.h PATH_SUFFIXES libdrm REQUIRED)
find_path(MINE_VULKAN_HEADERS vulkan/vulkan.h HINTS "${CMAKE_CURRENT_SOURCE_DIR}/vendor" REQUIRED)
find_library(MINE_VULKAN_LIBRARY NAMES vulkan REQUIRED)
add_library(mine_air SHARED src/air.cpp src/air_color.cpp)
target_include_directories(mine_air PUBLIC "$<BUILD_INTERFACE:${CMAKE_CURRENT_SOURCE_DIR}/include>"
  "$<INSTALL_INTERFACE:${CMAKE_INSTALL_INCLUDEDIR}/mine/metal>")
target_include_directories(mine_air SYSTEM PRIVATE "${MINE_LLVM_INCLUDE}"
  "${MINE_SPIRVTOOLS_INCLUDE}" "${CMAKE_CURRENT_SOURCE_DIR}/vendor")
target_link_libraries(mine_air PRIVATE "${MINE_LLVM_LIBRARY}" "${MINE_SPIRVTOOLS_LIBRARY}" Threads::Threads)
target_compile_options(mine_air PRIVATE -fexceptions -Wall -Wextra)
file(WRITE "${CMAKE_CURRENT_BINARY_DIR}/air.exports" "{ global: mine_air_*; local: *; };\n")
target_link_options(mine_air PRIVATE "LINKER:--version-script,${CMAKE_CURRENT_BINARY_DIR}/air.exports")
add_library(mine_metallib SHARED src/metallib.cpp)
target_link_libraries(mine_metallib PUBLIC mine_air)
target_compile_options(mine_metallib PRIVATE -Wall -Wextra)
file(WRITE "${CMAKE_CURRENT_BINARY_DIR}/metallib.exports" "{ global: mine_metallib_*; local: *; };\n")
target_link_options(mine_metallib PRIVATE "LINKER:--version-script,${CMAKE_CURRENT_BINARY_DIR}/metallib.exports")
add_library(mine_vk SHARED src/runtime.cpp)
target_link_libraries(mine_vk PUBLIC mine_air PRIVATE "${MINE_VULKAN_LIBRARY}" Threads::Threads)
target_include_directories(mine_vk SYSTEM PRIVATE "${MINE_VULKAN_HEADERS}")
target_compile_options(mine_vk PRIVATE -Wall -Wextra -Wno-missing-field-initializers)
file(WRITE "${CMAKE_CURRENT_BINARY_DIR}/vk.exports" "{ global: mine_vk_*; local: *; };\n")
target_link_options(mine_vk PRIVATE "LINKER:--version-script,${CMAKE_CURRENT_BINARY_DIR}/vk.exports")
find_path(MINE_CLANG_INCLUDE clang/Frontend/CompilerInstance.h HINTS "${MINE_LLVM_INCLUDE}" REQUIRED)
find_library(MINE_CLANG_CPP_LIBRARY NAMES clang-cpp clang-cpp.so.23.1 HINTS "${MINE_LLVM_LIBDIR}" REQUIRED)
add_library(mine_msl SHARED src/msl.cpp src/msl_preprocess.cpp)
target_include_directories(mine_msl PUBLIC "$<BUILD_INTERFACE:${CMAKE_CURRENT_SOURCE_DIR}/include>"
  "$<INSTALL_INTERFACE:${CMAKE_INSTALL_INCLUDEDIR}/mine/metal>")
target_include_directories(mine_msl SYSTEM PRIVATE "${MINE_CLANG_INCLUDE}" "${MINE_LLVM_INCLUDE}" "${MINE_SPIRVTOOLS_INCLUDE}" "${CMAKE_CURRENT_SOURCE_DIR}/vendor")
target_link_libraries(mine_msl PRIVATE "${MINE_CLANG_CPP_LIBRARY}" "${MINE_LLVM_LIBRARY}" "${MINE_SPIRVTOOLS_LIBRARY}" Threads::Threads)
target_compile_options(mine_msl PRIVATE -Wall -Wextra)
file(WRITE "${CMAKE_CURRENT_BINARY_DIR}/msl.exports" "{ global: mine_msl_*; local: *; };\n")
target_link_options(mine_msl PRIVATE "LINKER:--version-script,${CMAKE_CURRENT_BINARY_DIR}/msl.exports")
add_library(mine_gfx SHARED src/graphics.cpp)
target_include_directories(mine_gfx PUBLIC "$<BUILD_INTERFACE:${CMAKE_CURRENT_SOURCE_DIR}/include>"
  "$<INSTALL_INTERFACE:${CMAKE_INSTALL_INCLUDEDIR}/mine/metal>")
target_include_directories(mine_gfx SYSTEM PRIVATE "${MINE_VULKAN_HEADERS}" "${MINE_DRM_INCLUDE}" "${MINE_SPIRVTOOLS_INCLUDE}" "${CMAKE_CURRENT_SOURCE_DIR}/vendor")
target_link_libraries(mine_gfx PRIVATE mine_msl mine_air "${MINE_VULKAN_LIBRARY}" "${MINE_SPIRVTOOLS_LIBRARY}" Threads::Threads OpenSSL::Crypto)
target_compile_options(mine_gfx PRIVATE -Wall -Wextra -Wno-missing-field-initializers)
file(WRITE "${CMAKE_CURRENT_BINARY_DIR}/gfx.exports" "{ global: mine_gfx_*; local: *; };\n")
target_link_options(mine_gfx PRIVATE "LINKER:--version-script,${CMAKE_CURRENT_BINARY_DIR}/gfx.exports")
set_target_properties(mine_air mine_metallib mine_vk mine_msl mine_gfx PROPERTIES INSTALL_RPATH "$ORIGIN")
install(TARGETS mine_air mine_metallib mine_vk mine_msl mine_gfx LIBRARY DESTINATION "${CMAKE_INSTALL_LIBDIR}")
install(FILES "${CMAKE_CURRENT_SOURCE_DIR}/../../sdk/include/mine/metal_argument_buffer.h" include/mine_air.h include/mine_air_render.h include/mine_shader_constants.h include/mine_metallib.h include/mine_vk.h include/mine_msl.h include/mine_gfx.h include/mine_gfx_video.h include/mine_tensor.h DESTINATION "${CMAKE_INSTALL_INCLUDEDIR}/mine/metal")
install(FILES LICENSE README.md MSL-SUBSET.md FORMAT-OBSERVATIONS.md third_party/NOTICES.md DESTINATION "${CMAKE_INSTALL_DATADIR}/mine-metal")
install(DIRECTORY third_party/ DESTINATION "${CMAKE_INSTALL_DATADIR}/mine-metal/third_party")
install(FILES include/mine_gfx_adapter.h DESTINATION "${CMAKE_INSTALL_INCLUDEDIR}/mine/metal")
install(DIRECTORY validation/ DESTINATION "${CMAKE_INSTALL_DATADIR}/mine-metal/validation")
if(BUILD_TESTING)
  find_package(Python3 REQUIRED COMPONENTS Interpreter)
  find_program(MINE_LLVM_AS NAMES llvm-as-23 llvm-as REQUIRED)
  execute_process(COMMAND "${MINE_LLVM_AS}" --version OUTPUT_VARIABLE MINE_LLVM_AS_VERSION
    OUTPUT_STRIP_TRAILING_WHITESPACE COMMAND_ERROR_IS_FATAL ANY)
  if(NOT MINE_LLVM_AS_VERSION MATCHES "LLVM version 23\\.")
    message(FATAL_ERROR "The authored AIR fixture requires llvm-as23")
  endif()
  file(MAKE_DIRECTORY "${CMAKE_CURRENT_BINARY_DIR}/fixtures")
  configure_file(fixtures/compute.ll fixtures/compute.ll COPYONLY)
  add_custom_command(OUTPUT "${CMAKE_CURRENT_BINARY_DIR}/fixtures/compute.bc"
    COMMAND "${MINE_LLVM_AS}" "${CMAKE_CURRENT_SOURCE_DIR}/fixtures/compute.ll"
      -o "${CMAKE_CURRENT_BINARY_DIR}/fixtures/compute.bc"
    DEPENDS fixtures/compute.ll VERBATIM)
  add_custom_target(mine_metal_fixtures ALL DEPENDS "${CMAKE_CURRENT_BINARY_DIR}/fixtures/compute.bc")
  add_test(NAME metal_air_semantics COMMAND "${Python3_EXECUTABLE}"
    "${CMAKE_CURRENT_SOURCE_DIR}/tests/check_compiler.py" "$<TARGET_FILE:mine_air>" "${CMAKE_CURRENT_BINARY_DIR}")
  set_tests_properties(metal_air_semantics PROPERTIES TIMEOUT 30)
  add_test(NAME metal_air_intrinsics COMMAND "${Python3_EXECUTABLE}"
    "${CMAKE_CURRENT_SOURCE_DIR}/tests/check_air_intrinsics.py"
    --air "$<TARGET_FILE:mine_air>" --cpu-only
    --fixture "${CMAKE_CURRENT_SOURCE_DIR}/fixtures/intrinsics.ll"
    --output-dir "${CMAKE_CURRENT_BINARY_DIR}")
  set_tests_properties(metal_air_intrinsics PROPERTIES TIMEOUT 30)
  add_test(NAME metal_air_loops COMMAND "${Python3_EXECUTABLE}" -B
    "${CMAKE_CURRENT_SOURCE_DIR}/tests/check_air_loops.py"
    --air "$<TARGET_FILE:mine_air>" --fixture "${CMAKE_CURRENT_SOURCE_DIR}/fixtures/loops.ll"
    --output-dir "${CMAKE_CURRENT_BINARY_DIR}")
  set_tests_properties(metal_air_loops PROPERTIES TIMEOUT 30)
  add_test(NAME metal_air_half COMMAND "${Python3_EXECUTABLE}" -B
    "${CMAKE_CURRENT_SOURCE_DIR}/tests/check_air_half.py" --air "$<TARGET_FILE:mine_air>"
    --fixtures "${CMAKE_CURRENT_SOURCE_DIR}/fixtures" --output-dir "${CMAKE_CURRENT_BINARY_DIR}")
  set_tests_properties(metal_air_half PROPERTIES TIMEOUT 30)
  add_test(NAME metal_air_argument_layout COMMAND "${Python3_EXECUTABLE}" -B
    "${CMAKE_CURRENT_SOURCE_DIR}/tests/check_air_argument_layout.py" "$<TARGET_FILE:mine_air>")
  add_test(NAME metal_air_graphics COMMAND "${Python3_EXECUTABLE}" -B
    "${CMAKE_CURRENT_SOURCE_DIR}/tests/check_air_graphics.py" --air "$<TARGET_FILE:mine_air>"
    --fixture "${CMAKE_CURRENT_SOURCE_DIR}/fixtures/graphics_optional.ll"
    --vertex-resources "${CMAKE_CURRENT_SOURCE_DIR}/fixtures/graphics_vertex_resources.ll"
    --sample-size "${CMAKE_CURRENT_SOURCE_DIR}/fixtures/graphics_sample_size.ll"
    --output-dir "${CMAKE_CURRENT_BINARY_DIR}")
  set_tests_properties(metal_air_graphics PROPERTIES TIMEOUT 30)
  add_test(NAME metal_air_structured COMMAND "${Python3_EXECUTABLE}" -B
    "${CMAKE_CURRENT_SOURCE_DIR}/tests/check_air_structured.py" --air "$<TARGET_FILE:mine_air>"
    --fixture "${CMAKE_CURRENT_SOURCE_DIR}/fixtures/graphics_structured.ll"
    --packed-fixture "${CMAKE_CURRENT_SOURCE_DIR}/fixtures/graphics_packed_uniform.ll"
    --device-fixture "${CMAKE_CURRENT_SOURCE_DIR}/fixtures/graphics_device_buffers.ll"
    --write-fixture "${CMAKE_CURRENT_SOURCE_DIR}/fixtures/graphics_device_writes.ll"
    --output-dir "${CMAKE_CURRENT_BINARY_DIR}")
  set_tests_properties(metal_air_structured PROPERTIES TIMEOUT 30)
  add_test(NAME metal_metallib_semantics COMMAND "${Python3_EXECUTABLE}"
    "${CMAKE_CURRENT_SOURCE_DIR}/tests/check_container.py" "$<TARGET_FILE:mine_metallib>"
    "$<TARGET_FILE:mine_air>" "${CMAKE_CURRENT_BINARY_DIR}" "${MINE_LLVM_AS}")
  set_tests_properties(metal_metallib_semantics PROPERTIES TIMEOUT 30)
  add_executable(mine_metal_runtime_test tests/runtime.cpp)
  target_link_libraries(mine_metal_runtime_test PRIVATE mine_vk mine_metallib)
  target_compile_options(mine_metal_runtime_test PRIVATE -ffp-contract=off -Wall -Wextra)
  add_executable(mine_metal_compiler_benchmark tests/compiler_benchmark.cpp)
  target_link_libraries(mine_metal_compiler_benchmark PRIVATE mine_air)
  add_executable(mine_msl_compiler_test tests/msl_compiler.cpp)
  target_link_libraries(mine_msl_compiler_test PRIVATE mine_msl Threads::Threads)
  add_test(NAME metal_msl_semantics COMMAND mine_msl_compiler_test "${CMAKE_CURRENT_SOURCE_DIR}/fixtures/msl_graphics.metal")
  set_tests_properties(metal_msl_semantics PROPERTIES TIMEOUT 30)
  add_executable(mine_render_descriptor_concurrency_test tests/render_descriptor_concurrency.cpp)
  target_link_libraries(mine_render_descriptor_concurrency_test PRIVATE mine_gfx mine_msl Threads::Threads)
  add_test(NAME metal_render_descriptor_concurrency COMMAND mine_render_descriptor_concurrency_test)
  set_tests_properties(metal_render_descriptor_concurrency PROPERTIES TIMEOUT 30 SKIP_RETURN_CODE 77)
  find_program(MINE_MSL_SPIRV_VAL NAMES spirv-val REQUIRED)
  add_test(NAME metal_msl_components COMMAND "${Python3_EXECUTABLE}"
    "${CMAKE_CURRENT_SOURCE_DIR}/tests/check_msl_components.py" "$<TARGET_FILE:mine_msl>" "${MINE_MSL_SPIRV_VAL}")
  set_tests_properties(metal_msl_components PROPERTIES TIMEOUT 30)
  add_executable(mine_msl_phase_benchmark tests/msl_benchmark.cpp)
  target_link_libraries(mine_msl_phase_benchmark PRIVATE mine_msl)
  # Cold/warm two-stage translation benchmark with byte-distinct cold sources.
  add_executable(mine_msl_translation_benchmark tests/msl_phase_benchmark.cpp)
  target_link_libraries(mine_msl_translation_benchmark PRIVATE mine_msl)
  option(MINE_METAL_GPU_TESTS "Run real hardware and synchronization-validation test" OFF)
  set(MINE_METAL_TEST_ICD "" CACHE FILEPATH "Optional explicitly selected Vulkan ICD for this test")
  set(MINE_METAL_TEST_VENDOR "0" CACHE STRING "Required PCI vendor for this test; 0 selects a hardware GPU")
  if(MINE_METAL_GPU_TESTS)
    add_executable(mine_compute_subranges_test tests/compute_subranges.cpp)
    target_link_libraries(mine_compute_subranges_test PRIVATE mine_gfx mine_air mine_msl Threads::Threads)
    add_test(NAME metal_compute_subranges COMMAND mine_compute_subranges_test)
    set_tests_properties(metal_compute_subranges PROPERTIES TIMEOUT 15
      ENVIRONMENT "MINE_METAL_TEST_VENDOR=${MINE_METAL_TEST_VENDOR};VK_LAYER_VALIDATE_SYNC=1")
    if(MINE_METAL_TEST_ICD)
      set_property(TEST metal_compute_subranges APPEND PROPERTY ENVIRONMENT "VK_DRIVER_FILES=${MINE_METAL_TEST_ICD}")
    endif()
    add_executable(mine_msl_graphics_test tests/msl_graphics.cpp)
    target_link_libraries(mine_msl_graphics_test PRIVATE mine_msl "${MINE_VULKAN_LIBRARY}")
    target_include_directories(mine_msl_graphics_test SYSTEM PRIVATE "${MINE_VULKAN_HEADERS}")
    target_compile_options(mine_msl_graphics_test PRIVATE -ffp-contract=off)
    add_executable(mine_msl_features_test tests/msl_features.cpp)
    target_link_libraries(mine_msl_features_test PRIVATE mine_msl "${MINE_VULKAN_LIBRARY}")
    target_include_directories(mine_msl_features_test SYSTEM PRIVATE "${MINE_VULKAN_HEADERS}")
    target_compile_options(mine_msl_features_test PRIVATE -ffp-contract=off)
    add_test(NAME metal_msl_features COMMAND mine_msl_features_test)
    add_test(NAME metal_msl_graphics COMMAND mine_msl_graphics_test
      "${CMAKE_CURRENT_SOURCE_DIR}/fixtures/msl_graphics.metal" "${CMAKE_CURRENT_BINARY_DIR}/msl-graphics.rgba")
    add_test(NAME metal_msl_graphics_constants COMMAND mine_msl_graphics_test
      "${CMAKE_CURRENT_SOURCE_DIR}/fixtures/msl_constants.metal" "${CMAKE_CURRENT_BINARY_DIR}/msl-constants.rgba")
    set_tests_properties(metal_msl_graphics metal_msl_graphics_constants PROPERTIES TIMEOUT 45
      ENVIRONMENT "VK_INSTANCE_LAYERS=VK_LAYER_KHRONOS_validation;VK_LAYER_VALIDATE_SYNC=1;MINE_METAL_TEST_VENDOR=${MINE_METAL_TEST_VENDOR}")
    set_tests_properties(metal_msl_features PROPERTIES TIMEOUT 60
      ENVIRONMENT "VK_INSTANCE_LAYERS=VK_LAYER_KHRONOS_validation;VK_LAYER_VALIDATE_SYNC=1;MINE_METAL_TEST_VENDOR=${MINE_METAL_TEST_VENDOR}")
    add_test(NAME metal_vulkan_compute COMMAND mine_metal_runtime_test "${CMAKE_CURRENT_BINARY_DIR}/fixtures/compute.ll")
    add_test(NAME metal_metallib_compute COMMAND mine_metal_runtime_test "${CMAKE_CURRENT_BINARY_DIR}/fixtures/compute.metallib")
    add_test(NAME metal_metallib_second_kernel COMMAND mine_metal_runtime_test "${CMAKE_CURRENT_BINARY_DIR}/fixtures/compute.metallib")
    add_test(NAME metal_vulkan_storage_image COMMAND "${Python3_EXECUTABLE}"
      "${CMAKE_CURRENT_SOURCE_DIR}/tests/check_storage_image.py"
      --air "$<TARGET_FILE:mine_air>" --vk "$<TARGET_FILE:mine_vk>"
      --fixture "${CMAKE_CURRENT_SOURCE_DIR}/fixtures/storage.ll"
      --output-dir "${CMAKE_CURRENT_BINARY_DIR}")
    add_test(NAME metal_vulkan_constant_fp COMMAND "${Python3_EXECUTABLE}"
      "${CMAKE_CURRENT_SOURCE_DIR}/tests/check_air_admission.py"
      --air "$<TARGET_FILE:mine_air>" --vk "$<TARGET_FILE:mine_vk>"
      --fixture "${CMAKE_CURRENT_SOURCE_DIR}/fixtures/admission.ll"
      --output-dir "${CMAKE_CURRENT_BINARY_DIR}")
    add_test(NAME metal_vulkan_shared_merge COMMAND "${Python3_EXECUTABLE}"
      "${CMAKE_CURRENT_SOURCE_DIR}/tests/check_shared_merge.py"
      --air "$<TARGET_FILE:mine_air>" --vk "$<TARGET_FILE:mine_vk>"
      --fixture "${CMAKE_CURRENT_SOURCE_DIR}/fixtures/shared_merge.ll"
      --output-dir "${CMAKE_CURRENT_BINARY_DIR}")
    add_test(NAME metal_vulkan_intrinsics COMMAND "${Python3_EXECUTABLE}"
      "${CMAKE_CURRENT_SOURCE_DIR}/tests/check_air_intrinsics.py"
      --air "$<TARGET_FILE:mine_air>" --vk "$<TARGET_FILE:mine_vk>"
      --fixture "${CMAKE_CURRENT_SOURCE_DIR}/fixtures/intrinsics.ll"
      --output-dir "${CMAKE_CURRENT_BINARY_DIR}")
    set_tests_properties(metal_metallib_compute metal_metallib_second_kernel PROPERTIES DEPENDS metal_metallib_semantics)
    set_tests_properties(metal_vulkan_compute metal_metallib_compute metal_metallib_second_kernel metal_vulkan_storage_image metal_vulkan_constant_fp metal_vulkan_shared_merge metal_vulkan_intrinsics PROPERTIES TIMEOUT 45
      ENVIRONMENT "MINE_METAL_TEST_VENDOR=${MINE_METAL_TEST_VENDOR}")
    set_property(TEST metal_metallib_second_kernel APPEND PROPERTY ENVIRONMENT
      "MINE_METAL_TEST_ENTRY=fixture_arbitrary_42" "MINE_METAL_TEST_ADD_CONSTANT=19")
    if(MINE_METAL_TEST_ICD)
      set_property(TEST metal_msl_graphics metal_msl_graphics_constants metal_msl_features APPEND PROPERTY ENVIRONMENT
        "VK_DRIVER_FILES=${MINE_METAL_TEST_ICD}")
      set_property(TEST metal_vulkan_compute metal_metallib_compute metal_metallib_second_kernel metal_vulkan_storage_image metal_vulkan_constant_fp metal_vulkan_shared_merge metal_vulkan_intrinsics
        APPEND PROPERTY ENVIRONMENT "VK_DRIVER_FILES=${MINE_METAL_TEST_ICD}")
    endif()
  endif()
endif()

if(BUILD_TESTING)
  add_executable(mine-metal-external-states tests/external_states.cpp)
  target_include_directories(mine-metal-external-states PRIVATE include src vendor "${MINE_DRM_INCLUDE}")
  target_compile_options(mine-metal-external-states PRIVATE -O0 -ffunction-sections -fdata-sections)
  target_link_options(mine-metal-external-states PRIVATE "LINKER:--gc-sections")
  target_link_libraries(mine-metal-external-states PRIVATE "${MINE_VULKAN_LIBRARY}" Threads::Threads OpenSSL::Crypto)
  add_test(NAME metal_external_states COMMAND mine-metal-external-states)
  set_tests_properties(metal_external_states PROPERTIES TIMEOUT 15 ENVIRONMENT "VK_ICD_FILENAMES=/dev/null;__EGL_VENDOR_LIBRARY_FILENAMES=/dev/null")
endif()

# Built without running hardware work; the explicit Wayland acceptance runner
# selects one device/ICD at a time. This is not part of the CPU CTest matrix.
if(BUILD_TESTING)
  find_library(MINE_METAL_EGL_LIBRARY NAMES EGL REQUIRED)
  find_library(MINE_METAL_GL_LIBRARY NAMES GL REQUIRED)
  add_executable(mine-metal-dmabuf-interop tests/dmabuf_interop.cpp)
  target_include_directories(mine-metal-dmabuf-interop PRIVATE include vendor)
  target_link_libraries(mine-metal-dmabuf-interop PRIVATE mine_gfx mine_msl "${MINE_METAL_EGL_LIBRARY}" "${MINE_METAL_GL_LIBRARY}" Threads::Threads)
endif()
