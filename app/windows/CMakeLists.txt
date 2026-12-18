# Project-level configuration.
cmake_minimum_required(VERSION 3.14)
project(keeva LANGUAGES CXX)

set(BINARY_NAME "Keeva")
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

get_filename_component(KEEVA_ROOT "${CMAKE_CURRENT_SOURCE_DIR}/../.." ABSOLUTE)
if(NOT DEFINED FLUTTER_TARGET_PLATFORM)
  set(FLUTTER_TARGET_PLATFORM "windows-x64")
endif()
if("${FLUTTER_TARGET_PLATFORM}" STREQUAL "windows-arm64")
  set(_KEEVA_RUST_TARGET "aarch64-pc-windows-msvc")
  set(_KEEVA_EXPECTED_PE_MACHINE "64aa")
else()
  set(_KEEVA_RUST_TARGET "x86_64-pc-windows-msvc")
  set(_KEEVA_EXPECTED_PE_MACHINE "6486")
endif()

set(_KEEVA_DROPBOX_CLIENT_ID "$ENV{KEEVA_DROPBOX_CLIENT_ID}")
if("${_KEEVA_DROPBOX_CLIENT_ID}" STREQUAL "" AND EXISTS "${KEEVA_ROOT}/.env")
  file(STRINGS "${KEEVA_ROOT}/.env" _KEEVA_ENV_LINES ENCODING UTF-8)
  foreach(_line IN LISTS _KEEVA_ENV_LINES)
    string(STRIP "${_line}" _trimmed)
    if(_trimmed MATCHES "^KEEVA_DROPBOX_CLIENT_ID=(.*)$")
      set(_val "${CMAKE_MATCH_1}")
      string(STRIP "${_val}" _val)
      string(REGEX REPLACE "^['\"]|['\"]$" "" _val "${_val}")
      set(_KEEVA_DROPBOX_CLIENT_ID "${_val}")
    endif()
  endforeach()
endif()
if("${_KEEVA_DROPBOX_CLIENT_ID}" STREQUAL "YOUR_DROPBOX_APP_KEY_HERE")
  set(_KEEVA_DROPBOX_CLIENT_ID "")
endif()

if(NOT DEFINED KEEVA_FACADE_DLL OR "${KEEVA_FACADE_DLL}" STREQUAL "")
  set(KEEVA_FACADE_DLL "${KEEVA_ROOT}/target/${_KEEVA_RUST_TARGET}/release/keeva_facade.dll")
  separate_arguments(_KEEVA_CARGO_ARGS NATIVE_COMMAND "$ENV{KEEVA_CARGO_ARGS}")
  if(NOT "${_KEEVA_DROPBOX_CLIENT_ID}" STREQUAL "")
    set(_KEEVA_CARGO_ENV_CMD ${CMAKE_COMMAND} -E env "KEEVA_DROPBOX_CLIENT_ID=${_KEEVA_DROPBOX_CLIENT_ID}")
  else()
    set(_KEEVA_CARGO_ENV_CMD)
  endif()
  add_custom_target(keeva_facade_build
    COMMAND ${_KEEVA_CARGO_ENV_CMD} cargo build ${_KEEVA_CARGO_ARGS} --locked -p keeva_facade
      --target ${_KEEVA_RUST_TARGET} --release --target-dir "${KEEVA_ROOT}/target"
    WORKING_DIRECTORY "${KEEVA_ROOT}"
    VERBATIM)
  add_dependencies(flutter_assemble keeva_facade_build)
endif()

add_custom_target(keeva_facade_copy ALL
  COMMAND ${CMAKE_COMMAND}
    "-DKEEVA_FACADE_DLL=${KEEVA_FACADE_DLL}"
    "-D_KEEVA_EXPECTED_PE_MACHINE=${_KEEVA_EXPECTED_PE_MACHINE}"
    "-DFLUTTER_TARGET_PLATFORM=${FLUTTER_TARGET_PLATFORM}"
    -P "${CMAKE_CURRENT_SOURCE_DIR}/CheckFacade.cmake"
  COMMAND ${CMAKE_COMMAND} -E copy_if_different
    "${KEEVA_FACADE_DLL}"
    "$<TARGET_FILE_DIR:${BINARY_NAME}>/keeva_facade.dll"
  VERBATIM)
add_dependencies(keeva_facade_copy flutter_assemble)

set(BUILD_BUNDLE_DIR "$<TARGET_FILE_DIR:${BINARY_NAME}>")
set(CMAKE_VS_INCLUDE_INSTALL_TO_DEFAULT_BUILD 1)
if(CMAKE_INSTALL_PREFIX_INITIALIZED_TO_DEFAULT)
  set(CMAKE_INSTALL_PREFIX "${BUILD_BUNDLE_DIR}" CACHE PATH "..." FORCE)
endif()

set(INSTALL_BUNDLE_DATA_DIR "${CMAKE_INSTALL_PREFIX}/data")
set(INSTALL_BUNDLE_LIB_DIR "${CMAKE_INSTALL_PREFIX}")

install(TARGETS ${BINARY_NAME} RUNTIME DESTINATION "${CMAKE_INSTALL_PREFIX}"
  COMPONENT Runtime)
install(TARGETS KeevaNativeMessagingHost RUNTIME DESTINATION "${CMAKE_INSTALL_PREFIX}"
  COMPONENT Runtime)
install(FILES "${FLUTTER_ICU_DATA_FILE}" DESTINATION "${INSTALL_BUNDLE_DATA_DIR}"
  COMPONENT Runtime)
install(FILES "${FLUTTER_LIBRARY}" DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
  COMPONENT Runtime)
install(FILES "${KEEVA_FACADE_DLL}" DESTINATION "${INSTALL_BUNDLE_LIB_DIR}"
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
