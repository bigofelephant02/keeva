# Project-level configuration.
cmake_minimum_required(VERSION 3.14)
project(keelune LANGUAGES CXX)

set(BINARY_NAME "Keelune")
cmake_policy(VERSION 3.14...3.25)

get_property(IS_MULTICONFIG GLOBAL PROPERTY GENERATOR_IS_MULTI_CONFIG)
if(IS_MULTICONFIG)
  set(CMAKE_CONFIGURATION_TYPES "Debug;Profile;Release"
    CACHE STRING "" FORCE)
else()
  if(NOT CMAKE_BUILD_TYPE AND NOT CMAKE_CONFIGURATION_TYPES)
    set(CMAKE_BUILD_TYPE "Debug" CACHE
      STRING "Flutter build mode" FORCE)
    set_property(CACHE CMAKE_BUILD_TYPE PROPERTY STRINGS
      "Debug" "Profile" "Release")
  endif()
endif()
set(CMAKE_EXE_LINKER_FLAGS_PROFILE "${CMAKE_EXE_LINKER_FLAGS_RELEASE}")
set(CMAKE_SHARED_LINKER_FLAGS_PROFILE "${CMAKE_SHARED_LINKER_FLAGS_RELEASE}")
set(CMAKE_C_FLAGS_PROFILE "${CMAKE_C_FLAGS_RELEASE}")
set(CMAKE_CXX_FLAGS_PROFILE "${CMAKE_CXX_FLAGS_RELEASE}")

add_definitions(-DUNICODE -D_UNICODE)

function(APPLY_STANDARD_SETTINGS TARGET)
  target_compile_features(${TARGET} PUBLIC cxx_std_17)
  target_compile_options(${TARGET} PRIVATE /W4 /WX /wd4100 /utf-8)
  target_compile_options(${TARGET} PRIVATE /EHsc)
  target_compile_definitions(${TARGET} PRIVATE "_HAS_EXCEPTIONS=0")
  target_compile_definitions(${TARGET} PRIVATE "$<$<CONFIG:Debug>:_DEBUG>")
endfunction()

set(FLUTTER_MANAGED_DIR "${CMAKE_CURRENT_SOURCE_DIR}/flutter")
add_subdirectory(${FLUTTER_MANAGED_DIR})
add_subdirectory("runner")
add_subdirectory("native_messaging_host")
include(flutter/generated_plugins.cmake)

get_filename_component(KEELUNE_ROOT "${CMAKE_CURRENT_SOURCE_DIR}/../.." ABSOLUTE)
if(NOT DEFINED FLUTTER_TARGET_PLATFORM)
  set(FLUTTER_TARGET_PLATFORM "windows-x64")
endif()
if("${FLUTTER_TARGET_PLATFORM}" STREQUAL "windows-arm64")
  set(_KEELUNE_RUST_TARGET "aarch64-pc-windows-msvc")
  set(_KEELUNE_EXPECTED_PE_MACHINE "64aa")
else()
  set(_KEELUNE_RUST_TARGET "x86_64-pc-windows-msvc")
  set(_KEELUNE_EXPECTED_PE_MACHINE "6486")
endif()

if(NOT DEFINED KEELUNE_FACADE_DLL OR "${KEELUNE_FACADE_DLL}" STREQUAL "")
  if(EXISTS "${KEELUNE_ROOT}/target/${_KEELUNE_RUST_TARGET}/release/keelune_facade.dll")
    set(KEELUNE_FACADE_DLL "${KEELUNE_ROOT}/target/${_KEELUNE_RUST_TARGET}/release/keelune_facade.dll")
  elseif(NOT "${FLUTTER_TARGET_PLATFORM}" STREQUAL "windows-arm64" AND
         EXISTS "${KEELUNE_ROOT}/target/release/keelune_facade.dll")
    set(KEELUNE_FACADE_DLL "${KEELUNE_ROOT}/target/release/keelune_facade.dll")
  else()
    set(KEELUNE_FACADE_DLL "${KEELUNE_ROOT}/target/${_KEELUNE_RUST_TARGET}/release/keelune_facade.dll")
  endif()
endif()
if(NOT EXISTS "${KEELUNE_FACADE_DLL}")
  message(FATAL_ERROR "Missing keelune_facade.dll at ${KEELUNE_FACADE_DLL}. Run: cargo build --locked -p keelune_facade --target ${_KEELUNE_RUST_TARGET} --release")
endif()

# Verify PE COFF Machine matches the Flutter target architecture (little-endian uint16).
file(READ "${KEELUNE_FACADE_DLL}" _PE_DOS_HEX OFFSET 60 LIMIT 4 HEX)
string(SUBSTRING "${_PE_DOS_HEX}" 0 2 _PE_B0)
string(SUBSTRING "${_PE_DOS_HEX}" 2 2 _PE_B1)
string(SUBSTRING "${_PE_DOS_HEX}" 4 2 _PE_B2)
string(SUBSTRING "${_PE_DOS_HEX}" 6 2 _PE_B3)
math(EXPR _PE_OFFSET "0x${_PE_B3}${_PE_B2}${_PE_B1}${_PE_B0}")
math(EXPR _PE_MACHINE_OFFSET "${_PE_OFFSET} + 4")
file(READ "${KEELUNE_FACADE_DLL}" _PE_MACHINE_HEX OFFSET ${_PE_MACHINE_OFFSET} LIMIT 2 HEX)
if(NOT "${_PE_MACHINE_HEX}" STREQUAL "${_KEELUNE_EXPECTED_PE_MACHINE}")
  message(FATAL_ERROR "keelune_facade.dll architecture mismatch at ${KEELUNE_FACADE_DLL}: PE Machine=${_PE_MACHINE_HEX}, expected=${_KEELUNE_EXPECTED_PE_MACHINE} for ${FLUTTER_TARGET_PLATFORM}")
endif()

add_custom_target(keelune_facade_copy ALL
  COMMAND ${CMAKE_COMMAND} -E copy_if_different
    "${KEELUNE_FACADE_DLL}"
    "$<TARGET_FILE_DIR:${BINARY_NAME}>/keelune_facade.dll"
  DEPENDS "${KEELUNE_FACADE_DLL}"
  VERBATIM)

set(BUILD_BUNDLE_DIR "$<TARGET_FILE_DIR:${BINARY_NAME}>")
set(CMAKE_VS_INCLUDE_INSTALL_TO_DEFAULT_BUILD 1)
if(CMAKE_INSTALL_PREFIX_INITIALIZED_TO_DEFAULT)
  set(CMAKE_INSTALL_PREFIX "${BUILD_BUNDLE_DIR}" CACHE PATH "..." FORCE)
endif()

set(INSTALL_BUNDLE_DATA_DIR "${CMAKE_INSTALL_PREFIX}/data")
set(INSTALL_BUNDLE_LIB_DIR "${CMAKE_INSTALL_PREFIX}")

install(TARGETS ${BINARY_NAME} RUNTIME DESTINATION "${CMAKE_INSTALL_PREFIX}"
  COMPONENT Runtime)
install(TARGETS KeeluneNativeMessagingHost RUNTIME DESTINATION "${CMAKE_INSTALL_PREFIX}"
  COMPONENT Runtime)
install(FILES "${FLUTTER_ICU_DATA_FILE}" DESTINATION "${INSTALL_BUNDLE_DATA_DIR}"
  COMPONENT Runtime)
install(FILES "${FLUTTER_LIBRARY}" DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
  COMPONENT Runtime)
install(FILES "${KEELUNE_FACADE_DLL}" DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
  COMPONENT Runtime)

if(PLUGIN_BUNDLED_LIBRARIES)
  install(FILES "${PLUGIN_BUNDLED_LIBRARIES}"
    DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
    COMPONENT Runtime)
endif()

set(NATIVE_ASSETS_DIR "${PROJECT_BUILD_DIR}native_assets/windows/")
install(DIRECTORY "${NATIVE_ASSETS_DIR}"
   DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
   COMPONENT Runtime)

set(FLUTTER_ASSET_DIR_NAME "flutter_assets")
install(CODE "
  file(REMOVE_RECURSE \"${INSTALL_BUNDLE_DATA_DIR}/${FLUTTER_ASSET_DIR_NAME}\")
  " COMPONENT Runtime)
install(DIRECTORY "${PROJECT_BUILD_DIR}/${FLUTTER_ASSET_DIR_NAME}"
  DESTINATION "${INSTALL_BUNDLE_DATA_DIR}" COMPONENT Runtime)

install(FILES "${AOT_LIBRARY}" DESTINATION "${INSTALL_BUNDLE_DATA_DIR}"
  CONFIGURATIONS Profile;Release
  COMPONENT Runtime)
